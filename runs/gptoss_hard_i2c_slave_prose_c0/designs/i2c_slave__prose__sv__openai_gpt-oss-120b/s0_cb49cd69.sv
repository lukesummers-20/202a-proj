module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);
    // ------------------------------------------------------------
    // Glitch‑filtered SCL and SDA
    // ------------------------------------------------------------
    // Synchronise raw inputs
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;
    always_ff @(posedge clk) begin
        scl_sync_0 <= scl;
        scl_sync_1 <= scl_sync_0;

        sda_sync_0 <= sda_i;
        sda_sync_1 <= sda_sync_0;
    end

    // Filter: change is accepted only after 5 stable clock cycles
    localparam int FILTER_STABLE = 5;
    logic scl_filt, sda_filt;
    logic [$clog2(FILTER_STABLE):0] scl_cnt, sda_cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b0;
            scl_cnt  <= '0;
        end else if (scl_sync_1 != scl_filt) begin
            if (scl_cnt == FILTER_STABLE-1) begin
                scl_filt <= scl_sync_1;
                scl_cnt  <= '0;
            end else begin
                scl_cnt <= scl_cnt + 1;
            end
        end else begin
            scl_cnt <= '0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_filt <= 1'b0;
            sda_cnt  <= '0;
        end else if (sda_sync_1 != sda_filt) begin
            if (sda_cnt == FILTER_STABLE-1) begin
                sda_filt <= sda_sync_1;
                sda_cnt  <= '0;
            end else begin
                sda_cnt <= sda_cnt + 1;
            end
        end else begin
            sda_cnt <= '0;
        end
    end

    // Edge detection (one‑cycle delayed stable version)
    logic scl_filt_d, sda_filt_d;
    always_ff @(posedge clk) begin
        scl_filt_d <= scl_filt;
        sda_filt_d <= sda_filt;
    end
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    assign scl_rise =  ~scl_filt_d & scl_filt;
    assign scl_fall =   scl_filt_d & ~scl_filt;
    assign sda_rise =  ~sda_filt_d & sda_filt;
    assign sda_fall =   sda_filt_d & ~sda_filt;

    // ------------------------------------------------------------
    // START / STOP detection
    // ------------------------------------------------------------
    logic start_cond, stop_cond;
    assign start_cond = scl_filt & sda_fall; // SDA falling while SCL high
    assign stop_cond  = scl_filt & sda_rise; // SDA rising while SCL high

    // ------------------------------------------------------------
    // Internal registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR_RECV,
        S_ADDR_ACK,
        S_PTR_RECV,
        S_PTR_ACK,
        S_WR_RECV,
        S_WR_ACK,
        S_TX_BYTE,
        S_TX_ACK_SAMPLE
    } state_t;

    state_t state, state_next;

    logic [7:0] recv_shift, tx_shift;
    logic [2:0] bit_cnt;          // 7..0
    logic       rw_dir;           // 0 = write, 1 = read
    logic [7:0] reg_ptr;
    logic       addr_match;

    // 4 writable registers
    logic [7:0] reg_mem [0:3];

    // ------------------------------------------------------------
    // Helper function: read data for a given pointer
    // ------------------------------------------------------------
    function automatic logic [7:0] read_reg (input logic [7:0] ptr);
        case (ptr)
            8'd0: read_reg = reg_mem[0];
            8'd1: read_reg = reg_mem[1];
            8'd2: read_reg = reg_mem[2];
            8'd3: read_reg = reg_mem[3];
            8'd4: read_reg = reg4_i;
            8'd5: read_reg = reg5_i;
            8'd6: read_reg = reg6_i;
            8'd7: read_reg = reg7_i;
            default: read_reg = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Sequential logic: state transitions, counters, registers
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            sda_o        <= 1'b1;
            recv_shift   <= 8'd0;
            tx_shift     <= 8'd0;
            bit_cnt      <= 3'd0;
            rw_dir       <= 1'b0;
            reg_ptr      <= 8'd0;
            addr_match   <= 1'b0;
            // registers undefined after reset (as required)
        end else begin
            // Global START / STOP handling
            if (start_cond) begin
                state      <= S_ADDR_RECV;
                bit_cnt    <= 3'd7;
                recv_shift <= 8'd0;
                sda_o      <= 1'b1;          // release line
            end else if (stop_cond) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                // Default: keep SDA released unless a state forces it low
                if (state == S_IDLE) sda_o <= 1'b1;

                case (state)
                    // ------------------------------------------------
                    // Receive address byte
                    // ------------------------------------------------
                    S_ADDR_RECV: begin
                        if (scl_rise) begin
                            recv_shift[bit_cnt] <= sda_filt;
                            if (bit_cnt == 0) begin
                                addr_match <= (recv_shift[7:1] == 7'h3C);
                                rw_dir     <= recv_shift[0];
                                state      <= S_ADDR_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // ACK address byte
                    // ------------------------------------------------
                    S_ADDR_ACK: begin
                        if (addr_match) begin
                            // drive ACK (pull SDA low) while SCL is low
                            if (scl_filt == 1'b0) sda_o <= 1'b0;
                            else sda_o <= 1'b0; // keep low through whole ACK pulse
                            if (scl_rise) begin
                                sda_o <= 1'b1; // release after ACK
                                if (rw_dir) begin
                                    // READ: prepare first data byte
                                    tx_shift <= read_reg(reg_ptr);
                                    bit_cnt  <= 3'd7;
                                    state    <= S_TX_BYTE;
                                end else begin
                                    // WRITE: expect pointer byte
                                    state    <= S_PTR_RECV;
                                    bit_cnt  <= 3'd7;
                                    recv_shift <= 8'd0;
                                end
                            end
                        end else begin
                            // NACK: keep line released, wait for next start
                            if (scl_rise) state <= S_IDLE;
                        end
                    end
                    // ------------------------------------------------
                    // Receive pointer byte (write direction)
                    // ------------------------------------------------
                    S_PTR_RECV: begin
                        if (scl_rise) begin
                            recv_shift[bit_cnt] <= sda_filt;
                            if (bit_cnt == 0) begin
                                reg_ptr <= recv_shift;
                                state   <= S_PTR_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // ACK pointer byte
                    // ------------------------------------------------
                    S_PTR_ACK: begin
                        if (scl_filt == 1'b0) sda_o <= 1'b0; // pull low
                        if (scl_rise) begin
                            sda_o <= 1'b1;
                            state <= S_WR_RECV;
                            bit_cnt <= 3'd7;
                            recv_shift <= 8'd0;
                        end
                    end
                    // ------------------------------------------------
                    // Receive data byte (write direction)
                    // ------------------------------------------------
                    S_WR_RECV: begin
                        if (scl_rise) begin
                            recv_shift[bit_cnt] <= sda_filt;
                            if (bit_cnt == 0) begin
                                // write to register if address < 4
                                if (reg_ptr < 4) reg_mem[reg_ptr] <= recv_shift;
                                // increment pointer (wrap 8‑bit)
                                reg_ptr <= reg_ptr + 8'd1;
                                state   <= S_WR_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // ACK data byte (write direction)
                    // ------------------------------------------------
                    S_WR_ACK: begin
                        if (scl_filt == 1'b0) sda_o <= 1'b0; // ACK low
                        if (scl_rise) begin
                            sda_o <= 1'b1;
                            // ready for next data byte
                            state   <= S_WR_RECV;
                            bit_cnt <= 3'd7;
                            recv_shift <= 8'd0;
                        end
                    end
                    // ------------------------------------------------
                    // Transmit a data byte (read direction)
                    // ------------------------------------------------
                    S_TX_BYTE: begin
                        // drive bit during SCL low (falling edge)
                        if (scl_fall) begin
                            sda_o <= tx_shift[bit_cnt];
                        end
                        if (scl_rise) begin
                            if (bit_cnt == 0) begin
                                // all bits sent, release line for master's ACK
                                sda_o <= 1'b1;
                                state <= S_TX_ACK_SAMPLE;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // Sample master's ACK after transmitted byte
                    // ------------------------------------------------
                    S_TX_ACK_SAMPLE: begin
                        // Master drives ACK during this SCL pulse
                        if (scl_rise) begin
                            if (sda_filt == 1'b0) begin
                                // Master ACKed, advance pointer and send next byte
                                reg_ptr <= reg_ptr + 8'd1;
                                tx_shift <= read_reg(reg_ptr + 8'd1);
                                bit_cnt  <= 3'd7;
                                state    <= S_TX_BYTE;
                            end else begin
                                // NACK – stop transmitting, wait for next START
                                state <= S_IDLE;
                            end
                        end
                    end
                    default: begin
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Output register assignments
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

endmodule
