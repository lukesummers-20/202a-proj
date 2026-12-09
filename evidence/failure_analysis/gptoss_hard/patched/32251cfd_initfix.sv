/* verilator lint_off BLKANDNBLK */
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
    localparam int FILTER_CNT = 4;

    logic        scl_raw, sda_raw;
    logic [2:0]  scl_cnt, sda_cnt;
    logic        scl_filt, sda_filt;
    logic        scl_filt_prev, sda_filt_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_raw        <= 1'b1;
            sda_raw        <= 1'b1;
            scl_filt       <= 1'b1;
            sda_filt       <= 1'b1;
            scl_cnt        <= 3'd0;
            sda_cnt        <= 3'd0;
            scl_filt_prev  <= 1'b1;
            sda_filt_prev  <= 1'b1;
        end else begin
            // simple synchroniser
            scl_raw <= scl;
            sda_raw <= sda_i;

            // debounce SCL
            if (scl_raw == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 1;
                if (scl_cnt == FILTER_CNT-1)
                    scl_filt <= scl_raw;
            end

            // debounce SDA
            if (sda_raw == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 1;
                if (sda_cnt == FILTER_CNT-1)
                    sda_filt <= sda_raw;
            end

            // remember previous filtered values
            scl_filt_prev <= scl_filt;
            sda_filt_prev <= sda_filt;
        end
    end

    // edge / condition detection (all synchronous to clk)
    logic scl_fall; assign scl_fall = scl_filt_prev && !scl_filt;
    logic scl_rise; assign scl_rise = !scl_filt_prev && scl_filt;
    logic start_cond; assign start_cond = scl_filt && sda_filt_prev && !sda_filt; // SDA falls while SCL high
    logic stop_cond; assign stop_cond = scl_filt && !sda_filt_prev && sda_filt; // SDA rises while SCL high

    // ------------------------------------------------------------
    // Internal registers and state
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_RCV,          // receiving a byte (address, pointer, or data)
        ST_ACK,          // drive ACK (pull SDA low for one clock)
        ST_SEND,         // transmitting a byte (read)
        ST_WAIT_ACK      // waiting for master's ACK after a read byte
    } state_t;

    state_t          state, next_state;
    logic [7:0]       rx_shift;
    logic [7:0]       tx_shift;
    logic [2:0]       bit_cnt;          // counts 7..0 within a byte
    logic [7:0]       ptr;              // register pointer (0‑255)
    logic             dir_write;        // 0 = write, 1 = read
    logic             address_match;
    logic             expect_addr;      // true when next byte is address
    logic             expect_ptr;       // true when next byte is pointer (write)
    logic             master_ack;       // sampled after a read byte
    logic [7:0]       reg0, reg1, reg2, reg3; // internal storage

    // output assignments
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;
    assign sda_o  = sda_o_reg;

    // ------------------------------------------------------------
    // Helper functions
    // ------------------------------------------------------------
    function automatic logic [7:0] read_from_mem (input logic [7:0] p);
        if (p < 8) begin
            case (p)
                8'd0:  read_from_mem = reg0;
                8'd1:  read_from_mem = reg1;
                8'd2:  read_from_mem = reg2;
                8'd3:  read_from_mem = reg3;
                8'd4:  read_from_mem = reg4_i;
                8'd5:  read_from_mem = reg5_i;
                8'd6:  read_from_mem = reg6_i;
                8'd7:  read_from_mem = reg7_i;
                default: read_from_mem = 8'd0;
            endcase
        end else begin
            read_from_mem = 8'd0;
        end
    endfunction

    function automatic void write_to_mem (input logic [7:0] p, input logic [7:0] d);
        if (p < 8) begin
            case (p)
                8'd0:  reg0 = d;
                8'd1:  reg1 = d;
                8'd2:  reg2 = d;
                8'd3:  reg3 = d;
                default: ; // writes to read‑only regs ignored
            endcase
        end
        // writes to 8‑255 ignored (spec)
    endfunction

    // ------------------------------------------------------------
    // State machine (synchronous)
    // ------------------------------------------------------------
    logic sda_o_reg; // internal driver, 0 = pull low, 1 = release

    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= ST_IDLE;
            next_state     <= ST_IDLE;
            sda_o_reg      <= 1'b1;
            rx_shift       <= 8'd0;
            tx_shift       <= 8'd0;
            bit_cnt        <= 3'd0;
            ptr            <= 8'd0;
            dir_write      <= 1'b0;
            address_match  <= 1'b0;
            expect_addr    <= 1'b1;
            expect_ptr     <= 1'b0;
            master_ack     <= 1'b0;
            // registers left undefined – we clear them to 0 for synthesis
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
        end else begin
            // ----------------------------------------------------------------
            // Global abort on START, STOP or reset during any state
            // ----------------------------------------------------------------
            if (start_cond) begin
                state       <= ST_RCV;
                expect_addr <= 1'b1;
                expect_ptr  <= 1'b0;
                bit_cnt     <= 3'd7;
                rx_shift    <= 8'd0;
                sda_o_reg   <= 1'b1; // release line
            end else if (stop_cond) begin
                state       <= ST_IDLE;
                sda_o_reg   <= 1'b1;
            end else begin
                // ------------------------------------------------------------
                // Normal state transitions
                // ------------------------------------------------------------
                case (state)
                    ST_IDLE: begin
                        sda_o_reg <= 1'b1; // release line
                        if (start_cond) begin
                            state       <= ST_RCV;
                            expect_addr <= 1'b1;
                            expect_ptr  <= 1'b0;
                            bit_cnt     <= 3'd7;
                            rx_shift    <= 8'd0;
                        end
                    end

                    ST_RCV: begin
                        // sample a bit on each falling edge of SCL
                        if (scl_fall) begin
                            rx_shift <= {rx_shift[6:0], sda_filt};
                            if (bit_cnt == 3'd0) begin
                                state   <= ST_ACK; // byte complete
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end

                    ST_ACK: begin
                        // drive ACK low for the whole low period of the 9th clock
                        sda_o_reg <= 1'b0;
                        // Release ACK when SCL rises
                        if (scl_rise) begin
                            sda_o_reg <= 1'b1; // release line
                            // ----------------------------------------------------
                            // Process received byte
                            // ----------------------------------------------------
                            if (expect_addr) begin
                                address_match <= (rx_shift[7:1] == 7'h3C);
                                dir_write     <= rx_shift[0];
                                if (address_match) begin
                                    if (dir_write == 1'b0) begin
                                        // write transaction – next byte is pointer
                                        expect_addr <= 1'b0;
                                        expect_ptr  <= 1'b1;
                                        state       <= ST_RCV;
                                        bit_cnt     <= 3'd7;
                                    end else begin
                                        // read transaction – start sending data
                                        expect_addr <= 1'b0;
                                        // load data for first read byte
                                        tx_shift <= read_from_mem(ptr);
                                        state    <= ST_SEND;
                                        bit_cnt  <= 3'd7;
                                    end
                                end else begin
                                    // address not for this device – go idle
                                    state <= ST_IDLE;
                                end
                            end else if (expect_ptr) begin
                                // pointer byte received
                                ptr        <= rx_shift;
                                expect_ptr <= 1'b0;
                                // after pointer, next bytes are data writes
                                state      <= ST_RCV;
                                bit_cnt    <= 3'd7;
                            end else begin
                                // data byte in a write transaction
                                write_to_mem(ptr, rx_shift);
                                ptr <= ptr + 1;
                                // stay in receive state for possible more data
                                state   <= ST_RCV;
                                bit_cnt <= 3'd7;
                            end
                        end
                    end

                    ST_SEND: begin
                        // drive data bits on each falling edge of SCL
                        if (scl_fall) begin
                            sda_o_reg <= tx_shift[7];
                            tx_shift  <= {tx_shift[6:0], 1'b0};
                            if (bit_cnt == 3'd0) begin
                                state <= ST_WAIT_ACK; // all 8 bits sent
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end

                    ST_WAIT_ACK: begin
                        // ensure line is released during the ACK bit
                        sda_o_reg <= 1'b1;
                        // Sample master's ACK on the rising edge of SCL (ACK bit is valid while SCL high)
                        if (scl_rise) begin
                            master_ack <= (sda_filt == 1'b0); // 0 = ACK, 1 = NACK
                            // pointer always increments after a read byte (including last one)
                            ptr <= ptr + 1;
                            if (master_ack) begin
                                // continue sending next byte
                                tx_shift <= read_from_mem(ptr);
                                state    <= ST_SEND;
                                bit_cnt  <= 3'd7;
                            end else begin
                                // NACK – stop transmitting, go idle
                                state <= ST_IDLE;
                            end
                        end
                    end

                    default: begin
                        state <= ST_IDLE;
                    end
                endcase
            end
        end
    end
endmodule
