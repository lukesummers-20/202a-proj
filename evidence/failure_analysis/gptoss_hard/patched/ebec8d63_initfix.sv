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
    logic [4:0] scl_shift, sda_shift;
    logic       scl_filt, sda_filt;
    logic       scl_filt_r, sda_filt_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_shift <= 5'h1F;
            sda_shift <= 5'h1F;
        end else begin
            scl_shift <= {scl_shift[3:0], scl};
            sda_shift <= {sda_shift[3:0], sda_i};
        end
    end

    // filtered levels – change only after 5 identical samples
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            sda_filt <= 1'b1;
        end else begin
            if (scl_shift == 5'b11111) scl_filt <= 1'b1;
            else if (scl_shift == 5'b00000) scl_filt <= 1'b0;

            if (sda_shift == 5'b11111) sda_filt <= 1'b1;
            else if (sda_shift == 5'b00000) sda_filt <= 1'b0;
        end
    end

    // edge detection on filtered signals
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_r <= 1'b1;
            sda_filt_r <= 1'b1;
        end else begin
            scl_filt_r <= scl_filt;
            sda_filt_r <= sda_filt;
        end
    end

    logic scl_rising; assign scl_rising = scl_filt && !scl_filt_r;
    logic scl_falling; assign scl_falling = !scl_filt && scl_filt_r;
    logic start_cond; assign start_cond = scl_filt && sda_filt_r && !sda_filt; // SDA high→low while SCL high
    logic stop_cond; assign stop_cond = scl_filt && !sda_filt_r && sda_filt; // SDA low→high while SCL high

    // ------------------------------------------------------------
    // Registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE  = 3'd0,
        ST_ADDR  = 3'd1,
        ST_ACK   = 3'd2,
        ST_WRITE = 3'd3,
        ST_READ  = 3'd4
    } state_t;

    state_t    cur_state, nxt_state;

    logic [2:0] bit_cnt;          // counts bits 0‑7, 8 means end of byte
    logic [7:0] shift_reg;        // received byte
    logic [7:0] tx_byte;          // byte to transmit
    logic [7:0] pointer;         // register pointer
    logic [7:0] reg0, reg1, reg2, reg3;

    // output driver register
    logic sda_o_reg;
    assign sda_o = sda_o_reg;

    // expose internal registers to the top‑level ports
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // ------------------------------------------------------------
    // Main FSM (sequential part)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_state   <= ST_IDLE;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;
            pointer     <= 8'd0;
            reg0        <= 8'd0;
            reg1        <= 8'd0;
            reg2        <= 8'd0;
            reg3        <= 8'd0;
            sda_o_reg   <= 1'b1;               // release line
        end else begin
            // STOP aborts any ongoing transaction
            if (stop_cond) begin
                cur_state <= ST_IDLE;
                sda_o_reg <= 1'b1;
            end
            // START (or repeated START) restarts address reception
            else if (start_cond) begin
                cur_state <= ST_ADDR;
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
                sda_o_reg <= 1'b1;
            end else begin
                case (cur_state)
                    ST_IDLE: begin
                        // stay idle – nothing to do
                    end

                    // ------------------------------------------------
                    // ADDRESS RECEPTION
                    // ------------------------------------------------
                    ST_ADDR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        // after 8 bits, prepare ACK on the following falling edge
                        if (bit_cnt == 3'd8 && scl_falling) begin
                            cur_state <= ST_ACK;
                            sda_o_reg <= 1'b0; // drive ACK low
                        end
                    end

                    // ------------------------------------------------
                    // ACK (address or data)
                    // ------------------------------------------------
                    ST_ACK: begin
                        // keep ACK low for the whole clock pulse; release after rising edge
                        if (scl_rising) begin
                            sda_o_reg <= 1'b1; // release line

                            // decide next state based on what we just ACKed
                            if (bit_cnt == 3'd8) begin
                                // just ACKed address
                                // address byte is in shift_reg
                                if (shift_reg[7:1] == 7'h3C) begin
                                    // our device
                                    if (shift_reg[0] == 1'b0) begin
                                        // write direction
                                        cur_state <= ST_WRITE;
                                    end else begin
                                        // read direction
                                        cur_state <= ST_READ;
                                    end
                                end else begin
                                    // not our address – ignore until next START
                                    cur_state <= ST_IDLE;
                                end
                            end else begin
                                // ACK after a data byte in write mode – continue writing
                                cur_state <= ST_WRITE;
                            end
                            bit_cnt <= 3'd0;
                        end
                    end

                    // ------------------------------------------------
                    // WRITE (master -> slave)
                    // ------------------------------------------------
                    ST_WRITE: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        // after receiving a full byte, store it and ACK
                        if (bit_cnt == 3'd8 && scl_falling) begin
                            // store according to current pointer
                            case (pointer)
                                8'd0: reg0 <= shift_reg;
                                8'd1: reg1 <= shift_reg;
                                8'd2: reg2 <= shift_reg;
                                8'd3: reg3 <= shift_reg;
                                default: ; // write ignored for other addresses
                            endcase
                            pointer   <= pointer + 1;
                            cur_state <= ST_ACK;
                            sda_o_reg <= 1'b0; // ACK low
                        end
                    end

                    // ------------------------------------------------
                    // READ (slave -> master)
                    // ------------------------------------------------
                    ST_READ: begin
                        // load a new byte when starting a new byte (bit_cnt == 0) on falling edge
                        if (bit_cnt == 3'd0 && scl_falling) begin
                            case (pointer)
                                8'd0: tx_byte <= reg0;
                                8'd1: tx_byte <= reg1;
                                8'd2: tx_byte <= reg2;
                                8'd3: tx_byte <= reg3;
                                8'd4: tx_byte <= reg4_i;
                                8'd5: tx_byte <= reg5_i;
                                8'd6: tx_byte <= reg6_i;
                                8'd7: tx_byte <= reg7_i;
                                default: tx_byte <= 8'd0;
                            endcase
                        end

                        // drive bits while SCL is low
                        if (scl_falling) begin
                            if (bit_cnt < 3'd8) begin
                                sda_o_reg <= tx_byte[7 - bit_cnt];
                                bit_cnt   <= bit_cnt + 1;
                            end else begin
                                // after sending 8 bits, release line for master's ACK bit
                                sda_o_reg <= 1'b1;
                            end
                        end

                        // after the 9th clock (master ACK/NACK) sample SDA on rising edge
                        if (bit_cnt == 3'd8 && scl_rising) begin
                            if (sda_filt == 1'b0) begin
                                // master ACK – advance pointer and send next byte
                                pointer <= pointer + 1;
                                bit_cnt <= 3'd0;
                            end else begin
                                // master NACK – end transaction
                                cur_state <= ST_IDLE;
                            end
                        end
                    end

                    default: begin
                        cur_state <= ST_IDLE;
                    end
                endcase
            end
        end
    end
endmodule
