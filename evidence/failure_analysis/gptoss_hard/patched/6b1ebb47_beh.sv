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
    // Glitch filter (ignore pulses ≤ 4 clk cycles)
    // ------------------------------------------------------------
    logic [4:0] scl_shift, sda_shift;
    logic       scl_deb,   sda_deb;
    logic       scl_prev,  sda_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_shift <= 5'b11111;
            sda_shift <= 5'b11111;
            scl_deb   <= 1'b1;
            sda_deb   <= 1'b1;
            scl_prev  <= 1'b1;
            sda_prev  <= 1'b1;
        end else begin
            scl_shift <= {scl_shift[3:0], scl};
            sda_shift <= {sda_shift[3:0], sda_i};

            if (scl_shift == 5'b11111) scl_deb <= 1'b1;
            else if (scl_shift == 5'b00000) scl_deb <= 1'b0;

            if (sda_shift == 5'b11111) sda_deb <= 1'b1;
            else if (sda_shift == 5'b00000) sda_deb <= 1'b0;

            scl_prev <= scl_deb;
            sda_prev <= sda_deb;
        end
    end

    // Edge detection on debounced signals
    logic scl_rising, scl_falling;
    logic sda_rising, sda_falling;
    assign scl_rising   = (!scl_prev   && scl_deb);
    assign scl_falling  = ( scl_prev   && !scl_deb);
    assign sda_rising   = (!sda_prev   && sda_deb);
    assign sda_falling  = ( sda_prev   && !sda_deb);

    // ------------------------------------------------------------
    // I2C slave state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,          // receiving address byte
        S_ACK_ADDR,     // ACK/NACK for address
        S_WR_PTR,       // receiving register pointer
        S_ACK_WR_PTR,   // ACK for pointer
        S_WR_DATA,      // receiving data byte (write)
        S_ACK_WR_DATA,  // ACK for data byte
        S_RD_DATA,      // transmitting data byte (read)
        S_WAIT_ACK      // waiting for master's ACK after read byte
    } state_t;

    state_t   state, next_state;

    logic [7:0] reg_mem [0:3];   // internal R/W registers 0‑3
    logic [7:0] ptr;             // register pointer
    logic [7:0] shift_reg;       // shift register for RX
    logic [2:0] bit_cnt;         // 0‑7 bit counter
    logic [7:0] tx_reg;           // byte to transmit on read
    logic       addr_match;      // address = 0x3C ?
    logic       dir_read;        // R/W direction from address byte
    logic       ack_pending;      // drive ACK low on next SCL low
    logic       start_cond, stop_cond;

    // Detect START / STOP conditions
    assign start_cond = sda_falling && scl_deb;
    assign stop_cond  = sda_rising  && scl_deb;

    // Read register helper
    function automatic logic [7:0] read_reg (input logic [7:0] a);
        case (a)
            8'd0:   read_reg = reg_mem[0];
            8'd1:   read_reg = reg_mem[1];
            8'd2:   read_reg = reg_mem[2];
            8'd3:   read_reg = reg_mem[3];
            8'd4:   read_reg = reg4_i;
            8'd5:   read_reg = reg5_i;
            8'd6:   read_reg = reg6_i;
            8'd7:   read_reg = reg7_i;
            default:read_reg = 8'd0;
        endcase
    endfunction

    // Main state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            sda_o        <= 1'b1;
            ptr          <= 8'd0;
            ack_pending  <= 1'b0;
            // registers are left unchanged (unspecified after reset)
        end else begin
            // Default: release line unless we drive it later
            if (!ack_pending && state != S_RD_DATA) sda_o <= 1'b1;

            // START / STOP have priority
            if (start_cond) begin
                state    <= S_ADDR;
                bit_cnt  <= 3'd7;
                shift_reg<= 8'd0;
                ack_pending <= 1'b0;
                sda_o    <= 1'b1;
            end else if (stop_cond) begin
                state    <= S_IDLE;
                sda_o    <= 1'b1;
                ack_pending <= 1'b0;
            end else begin
                // State progression
                case (state)
                    S_IDLE: begin
                        // stay released
                        sda_o <= 1'b1;
                    end
                    // ----------------------------------------------------------------
                    // ADDRESS BYTE
                    // ----------------------------------------------------------------
                    S_ADDR: begin
                        if (scl_rising) begin
                            shift_reg[bit_cnt] <= sda_i;
                            if (bit_cnt == 0) begin
                                // address byte complete
                                addr_match <= (shift_reg[7:1] == 7'h3C);
                                dir_read   <= shift_reg[0];
                                state      <= S_ACK_ADDR;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ----------------------------------------------------------------
                    // ACK/NACK for address
                    // ----------------------------------------------------------------
                    S_ACK_ADDR: begin
                        if (addr_match) begin
                            // generate ACK: pull SDA low during next SCL low
                            if (scl_falling) begin
                                sda_o       <= 1'b0;
                                ack_pending <= 1'b1;
                            end
                            if (scl_falling && ack_pending) begin
                                sda_o       <= 1'b1;   // release after ACK bit
                                ack_pending <= 1'b0;
                                if (dir_read) begin
                                    // prepare first read byte
                                    tx_reg  <= read_reg(ptr);
                                    bit_cnt <= 3'd7;
                                    state   <= S_RD_DATA;
                                end else begin
                                    // write direction – next byte is pointer
                                    state   <= S_WR_PTR;
                                    bit_cnt <= 3'd7;
                                end
                            end
                        end else begin
                            // NACK: just stay released, go idle after ACK clock
                            if (scl_falling) begin
                                sda_o <= 1'b1;
                            end
                            if (scl_rising) state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------------------
                    // WRITE – receive pointer byte
                    // ----------------------------------------------------------------
                    S_WR_PTR: begin
                        if (scl_rising) begin
                            shift_reg[bit_cnt] <= sda_i;
                            if (bit_cnt == 0) begin
                                ptr      <= shift_reg; // store pointer
                                state    <= S_ACK_WR_PTR;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    S_ACK_WR_PTR: begin
                        if (scl_falling) begin
                            sda_o       <= 1'b0;
                            ack_pending <= 1'b1;
                        end
                        if (scl_falling && ack_pending) begin
                            sda_o       <= 1'b1;
                            ack_pending <= 1'b0;
                            state       <= S_WR_DATA;
                            bit_cnt     <= 3'd7;
                        end
                    end
                    // ----------------------------------------------------------------
                    // WRITE – receive data bytes
                    // ----------------------------------------------------------------
                    S_WR_DATA: begin
                        if (scl_rising) begin
                            shift_reg[bit_cnt] <= sda_i;
                            if (bit_cnt == 0) begin
                                // write to register 0‑3 if applicable
                                if (ptr[7:2] == 2'b00) begin // 0‑3
                                    case (ptr[1:0])
                                        2'd0: reg_mem[0] <= shift_reg;
                                        2'd1: reg_mem[1] <= shift_reg;
                                        2'd2: reg_mem[2] <= shift_reg;
                                        2'd3: reg_mem[3] <= shift_reg;
                                    endcase
                                end
                                // pointer increments (wrap automatically)
                                ptr       <= ptr + 1;
                                state     <= S_ACK_WR_DATA;
                            end else begin
                                bit_cnt   <= bit_cnt - 1;
                            end
                        end
                    end
                    S_ACK_WR_DATA: begin
                        if (scl_falling) begin
                            sda_o       <= 1'b0;
                            ack_pending <= 1'b1;
                        end
                        if (scl_falling && ack_pending) begin
                            sda_o       <= 1'b1;
                            ack_pending <= 1'b0;
                            state       <= S_WR_DATA;
                            bit_cnt     <= 3'd7;
                        end
                    end
                    // ----------------------------------------------------------------
                    // READ – transmit data byte
                    // ----------------------------------------------------------------
                    S_RD_DATA: begin
                        // Drive data on falling edge (while SCL low)
                        if (scl_falling) begin
                            sda_o <= tx_reg[bit_cnt];
                        end
                        if (scl_rising) begin
                            // after master sampled the bit
                            if (bit_cnt == 0) begin
                                // last bit transmitted – release line for ACK bit
                                sda_o <= 1'b1;
                                // pointer increments now (as spec requires)
                                ptr   <= ptr + 1;
                                state <= S_WAIT_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ----------------------------------------------------------------
                    // READ – wait for master ACK/NACK
                    // ----------------------------------------------------------------
                    S_WAIT_ACK: begin
                        if (scl_rising) begin
                            // Sample master's ACK bit
                            if (sda_i == 1'b0) begin
                                // Master ACK – prepare next byte
                                tx_reg  <= read_reg(ptr);
                                bit_cnt <= 3'd7;
                                state   <= S_RD_DATA;
                            end else begin
                                // Master NACK – stop sending
                                state   <= S_IDLE;
                                sda_o   <= 1'b1;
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
    // Drive output registers
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

endmodule
