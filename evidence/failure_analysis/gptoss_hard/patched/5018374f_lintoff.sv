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
    // Glitch filter (ignore pulses ≤4 clk cycles)
    // ------------------------------------------------------------
    localparam int FILTER = 5;
    logic [FILTER-1:0] scl_shift, sda_shift;
    logic              raw_scl_sync, raw_sda_sync;
    logic              filtered_scl, filtered_sda;
    logic              filtered_scl_prev, filtered_sda_prev;

    always_ff @(posedge clk) begin
        // two‑stage synchroniser
        raw_scl_sync <= scl;
        raw_sda_sync <= sda_i;

        // shift registers for filtering
        scl_shift <= {scl_shift[FILTER-2:0], raw_scl_sync};
        sda_shift <= {sda_shift[FILTER-2:0], raw_sda_sync};

        // produce filtered level when all bits agree
        if (&scl_shift)       filtered_scl <= 1'b1;
        else if (~|scl_shift) filtered_scl <= 1'b0;
        // otherwise keep previous filtered_scl

        if (&sda_shift)       filtered_sda <= 1'b1;
        else if (~|sda_shift) filtered_sda <= 1'b0;
        // otherwise keep previous filtered_sda
    end

    // ------------------------------------------------------------
    // Edge detection and START/STOP detection
    // ------------------------------------------------------------
    logic scl_rising, scl_falling;
    logic start_cond, stop_cond;

    always_ff @(posedge clk) begin
        filtered_scl_prev <= filtered_scl;
        filtered_sda_prev <= filtered_sda;
    end

    assign scl_rising =  filtered_scl && !filtered_scl_prev;
    assign scl_falling = !filtered_scl &&  filtered_scl_prev;

    assign start_cond =  filtered_scl && filtered_sda_prev && !filtered_sda;
    assign stop_cond  =  filtered_scl && !filtered_sda_prev &&  filtered_sda;

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,           // receiving address byte
        S_ACK_ADDR,       // ACK after address
        S_WR_PTR_RECV,   // receive pointer byte (write direction)
        S_WR_PTR_ACK,
        S_WR_DATA_RECV,  // receive data bytes
        S_WR_DATA_ACK,
        S_RD_SEND,       // transmit data byte
        S_RD_ACK          // wait for master's ACK/NACK
    } state_t;

    state_t               state, next_state;
    logic [7:0]           recv_shift, send_shift;
    logic [2:0]           bit_cnt;          // 0‑7
    logic                 dir_rw;           // 0 = write, 1 = read
    logic [7:0]           pointer;          // 8‑bit pointer
    logic [7:0]           reg0, reg1, reg2, reg3;

    // ------------------------------------------------------------
    // Default combinatorial assignments
    // ------------------------------------------------------------
    always_comb begin
        next_state = state; // stay unless changed
        // sda_o default is released
        sda_o = 1'b1;
        // other defaults
    end

    // ------------------------------------------------------------
    // Sequential state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // reset to known state
            state          <= S_IDLE;
            sda_o          <= 1'b1;
            pointer        <= 8'd0;
            recv_shift     <= 8'd0;
            send_shift     <= 8'd0;
            bit_cnt        <= 3'd0;
            dir_rw         <= 1'b0;
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
        end else begin
            // Global abort on START or STOP
            if (start_cond) begin
                state     <= S_ADDR;
                bit_cnt   <= 3'd0;
                recv_shift<= 8'd0;
                // line released
                sda_o     <= 1'b1;
            end else if (stop_cond) begin
                state     <= S_IDLE;
                sda_o     <= 1'b1;
            end else begin
                case (state)
                    // ------------------------------------------------
                    S_IDLE: begin
                        sda_o <= 1'b1;
                        if (start_cond) begin
                            state   <= S_ADDR;
                            bit_cnt <= 3'd0;
                            recv_shift <= 8'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_ADDR: begin
                        // receive 8 address bits on rising SCL edges
                        if (scl_rising) begin
                            recv_shift <= {recv_shift[6:0], filtered_sda};
                            bit_cnt    <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                dir_rw <= recv_shift[0]; // LSB is direction (after shift it is newest bit)
                                state  <= S_ACK_ADDR;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_ADDR: begin
                        // drive ACK low while SCL low
                        if (!filtered_scl) sda_o <= 1'b0; else sda_o <= 1'b1;
                        // after ACK pulse (rising edge) move on
                        if (scl_rising) begin
                            if (dir_rw) begin
                                // READ : load first byte to transmit
                                case (pointer)
                                    8'd0: send_shift <= reg0;
                                    8'd1: send_shift <= reg1;
                                    8'd2: send_shift <= reg2;
                                    8'd3: send_shift <= reg3;
                                    8'd4: send_shift <= reg4_i;
                                    8'd5: send_shift <= reg5_i;
                                    8'd6: send_shift <= reg6_i;
                                    8'd7: send_shift <= reg7_i;
                                    default: send_shift <= 8'd0;
                                endcase
                                bit_cnt <= 3'd0;
                                state   <= S_RD_SEND;
                            end else begin
                                // WRITE : next byte is pointer
                                state   <= S_WR_PTR_RECV;
                                bit_cnt <= 3'd0;
                                recv_shift <= 8'd0;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_WR_PTR_RECV: begin
                        if (scl_rising) begin
                            recv_shift <= {recv_shift[6:0], filtered_sda};
                            bit_cnt    <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                pointer <= recv_shift; // after shift, recv_shift holds full byte
                                state   <= S_WR_PTR_ACK;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_WR_PTR_ACK: begin
                        if (!filtered_scl) sda_o <= 1'b0; else sda_o <= 1'b1;
                        if (scl_rising) begin
                            // after ACK, prepare for data bytes
                            state   <= S_WR_DATA_RECV;
                            bit_cnt <= 3'd0;
                            recv_shift <= 8'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_WR_DATA_RECV: begin
                        if (scl_rising) begin
                            recv_shift <= {recv_shift[6:0], filtered_sda};
                            bit_cnt    <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                // write to registers 0‑3 only
                                case (pointer)
                                    8'd0: reg0 <= recv_shift;
                                    8'd1: reg1 <= recv_shift;
                                    8'd2: reg2 <= recv_shift;
                                    8'd3: reg3 <= recv_shift;
                                    default: ; // ignore writes to 4‑255
                                endcase
                                // increment pointer (wrap naturally)
                                pointer <= pointer + 8'd1;
                                state   <= S_WR_DATA_ACK;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_WR_DATA_ACK: begin
                        if (!filtered_scl) sda_o <= 1'b0; else sda_o <= 1'b1;
                        if (scl_rising) begin
                            // stay in data‑receive state for next byte
                            state   <= S_WR_DATA_RECV;
                            bit_cnt <= 3'd0;
                            recv_shift <= 8'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_RD_SEND: begin
                        // drive bits while SCL low
                        if (!filtered_scl) begin
                            sda_o <= send_shift[7 - bit_cnt];
                        end else begin
                            sda_o <= 1'b1; // release during high
                        end
                        // count bits on rising edges
                        if (scl_rising) begin
                            if (bit_cnt == 3'd7) begin
                                // all 8 bits sent
                                bit_cnt <= 3'd0;
                                state   <= S_RD_ACK;
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_RD_ACK: begin
                        // release line; master drives ACK during next low phase
                        sda_o <= 1'b1;
                        // capture master's ACK/NACK on the rising edge after the 9th low period
                        if (scl_rising) begin
                            if (filtered_sda == 1'b0) begin
                                // ACK : advance pointer and prepare next byte
                                pointer <= pointer + 8'd1;
                                case (pointer + 8'd1)
                                    8'd0: send_shift <= reg0;
                                    8'd1: send_shift <= reg1;
                                    8'd2: send_shift <= reg2;
                                    8'd3: send_shift <= reg3;
                                    8'd4: send_shift <= reg4_i;
                                    8'd5: send_shift <= reg5_i;
                                    8'd6: send_shift <= reg6_i;
                                    8'd7: send_shift <= reg7_i;
                                    default: send_shift <= 8'd0;
                                endcase
                                bit_cnt <= 3'd0;
                                state   <= S_RD_SEND;
                            end else begin
                                // NACK : wait for STOP or new START
                                state <= S_IDLE;
                            end
                        end
                    end
                    // ------------------------------------------------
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
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

endmodule
