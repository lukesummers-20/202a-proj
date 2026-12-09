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
    // -----------------------------------------------------------------------
    // Synchronise and debounce asynchronous inputs
    // -----------------------------------------------------------------------
    parameter int FILTER = 5;                     // ignore pulses ≤4 cycles
    logic scl_sync0, scl_sync1;
    logic sda_sync0, sda_sync1;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync0 <= 1'b1;
            scl_sync1 <= 1'b1;
            sda_sync0 <= 1'b1;
            sda_sync1 <= 1'b1;
        end else begin
            scl_sync0 <= scl;
            scl_sync1 <= scl_sync0;
            sda_sync0 <= sda_i;
            sda_sync1 <= sda_sync0;
        end
    end

    // Debounce / filter
    logic [2:0] scl_cnt, sda_cnt;                // enough for FILTER = 5
    logic       filtered_scl, filtered_sda;

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl <= 1'b1;
            filtered_sda <= 1'b1;
            scl_cnt      <= 3'd0;
            sda_cnt      <= 3'd0;
        end else begin
            // SCL filter
            if (scl_sync1 == filtered_scl) begin
                if (scl_cnt < FILTER) scl_cnt <= scl_cnt + 1;
            end else begin
                scl_cnt <= 3'd1;
            end
            if (scl_cnt == FILTER) filtered_scl <= scl_sync1;

            // SDA filter
            if (sda_sync1 == filtered_sda) begin
                if (sda_cnt < FILTER) sda_cnt <= sda_cnt + 1;
            end else begin
                sda_cnt <= 3'd1;
            end
            if (sda_cnt == FILTER) filtered_sda <= sda_sync1;
        end
    end

    // Edge detection (filtered signals)
    logic prev_scl, prev_sda;
    always_ff @(posedge clk) begin
        if (rst) begin
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            prev_scl <= filtered_scl;
            prev_sda <= filtered_sda;
        end
    end

    logic scl_rising, scl_falling;
    logic sda_rising, sda_falling;
    assign scl_rising   =  filtered_scl && !prev_scl;
    assign scl_falling  = !filtered_scl &&  prev_scl;
    assign sda_rising   =  filtered_sda && !prev_sda;
    assign sda_falling  = !filtered_sda &&  prev_sda;

    // START/STOP detection (must be stable for at least FILTER cycles)
    logic start_cond, stop_cond;
    assign start_cond = sda_falling && filtered_scl;
    assign stop_cond  = sda_rising  && filtered_scl;

    // -----------------------------------------------------------------------
    // FSM and registers
    // -----------------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,
        ST_ACK_ADDR,
        ST_PTR,
        ST_ACK_PTR,
        ST_WRITE,
        ST_ACK_WRITE,
        ST_READ,
        ST_READ_ACK
    } state_t;

    state_t          state;
    logic [7:0]      shift_reg;          // receives address, pointer or data
    logic [7:0]      pointer_reg;         // register pointer
    logic [7:0]      tx_byte;            // byte to transmit in read mode
    logic [2:0]      bit_cnt;            // 0‑7 for data bits (8 counts)
    logic            ack_val;            // 0 = ACK, 1 = NACK (for address)
    logic            direction_bit;      // R/W bit of address (0=write,1=read)
    logic            master_ack;         // sampled ACK from master (0=ACK)

    // -----------------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state           <= ST_IDLE;
            sda_o           <= 1'b1;
            shift_reg       <= 8'd0;
            pointer_reg     <= 8'd0;
            tx_byte         <= 8'd0;
            bit_cnt         <= 3'd0;
            ack_val         <= 1'b1;
            direction_bit   <= 1'b0;
            master_ack      <= 1'b1;
            reg0_o          <= 8'd0;
            reg1_o          <= 8'd0;
            reg2_o          <= 8'd0;
            reg3_o          <= 8'd0;
        end else begin
            // Highest priority: START or STOP
            if (start_cond) begin
                state       <= ST_ADDR;
                sda_o       <= 1'b1;          // release line
                bit_cnt     <= 3'd0;
                shift_reg   <= 8'd0;
            end else if (stop_cond) begin
                state       <= ST_IDLE;
                sda_o       <= 1'b1;
            end else begin
                case (state)
                    ST_IDLE: begin
                        // stay idle, line released
                        sda_o <= 1'b1;
                    end

                    // -----------------------------------------------------------
                    // ADDRESS BYTE RECEIPT
                    // -----------------------------------------------------------
                    ST_ADDR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], filtered_sda};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        if (bit_cnt == 3'd8 && scl_falling) begin
                            direction_bit <= shift_reg[0];
                            ack_val       <= (shift_reg[7:1] == 7'h3C) ? 1'b0 : 1'b1;
                            state         <= ST_ACK_ADDR;
                        end
                    end
                    ST_ACK_ADDR: begin
                        if (scl_falling) begin
                            sda_o <= ack_val;          // drive ACK/NACK
                        end
                        if (scl_rising) begin
                            sda_o <= 1'b1;             // release after ACK bit
                            if (ack_val == 1'b0) begin
                                if (direction_bit == 1'b0) begin
                                    state   <= ST_PTR;
                                end else begin
                                    // Prepare first read byte
                                    case (pointer_reg)
                                        8'h00: tx_byte <= reg0_o;
                                        8'h01: tx_byte <= reg1_o;
                                        8'h02: tx_byte <= reg2_o;
                                        8'h03: tx_byte <= reg3_o;
                                        8'h04: tx_byte <= reg4_i;
                                        8'h05: tx_byte <= reg5_i;
                                        8'h06: tx_byte <= reg6_i;
                                        8'h07: tx_byte <= reg7_i;
                                        default: tx_byte <= 8'h00;
                                    endcase
                                    bit_cnt <= 3'd0;
                                    state   <= ST_READ;
                                end
                            end else begin
                                state <= ST_IDLE;
                            end
                        end
                    end

                    // -----------------------------------------------------------
                    // POINTER BYTE RECEIPT (WRITE transfers)
                    // -----------------------------------------------------------
                    ST_PTR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], filtered_sda};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        if (bit_cnt == 3'd8 && scl_falling) begin
                            pointer_reg <= shift_reg;
                            state       <= ST_ACK_PTR;
                        end
                    end
                    ST_ACK_PTR: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0;               // ACK pointer
                        end
                        if (scl_rising) begin
                            sda_o   <= 1'b1;             // release
                            state   <= ST_WRITE;
                            bit_cnt <= 3'd0;
                            shift_reg <= 8'd0;
                        end
                    end

                    // -----------------------------------------------------------
                    // WRITE DATA BYTE RECEIPT
                    // -----------------------------------------------------------
                    ST_WRITE: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], filtered_sda};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        if (bit_cnt == 3'd8 && scl_falling) begin
                            // Write to registers 0‑3 if applicable
                            if (pointer_reg[7:0] <= 8'h03) begin
                                case (pointer_reg[1:0])
                                    2'd0: reg0_o <= shift_reg;
                                    2'd1: reg1_o <= shift_reg;
                                    2'd2: reg2_o <= shift_reg;
                                    2'd3: reg3_o <= shift_reg;
                                endcase
                            end
                            // Increment pointer (wrap automatically)
                            pointer_reg <= pointer_reg + 1'b1;
                            state       <= ST_ACK_WRITE;
                        end
                    end
                    ST_ACK_WRITE: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0;               // ACK data byte
                        end
                        if (scl_rising) begin
                            sda_o   <= 1'b1;             // release
                            state   <= ST_WRITE;
                            bit_cnt <= 3'd0;
                            shift_reg <= 8'd0;
                        end
                    end

                    // -----------------------------------------------------------
                    // READ BYTE TRANSMISSION
                    // -----------------------------------------------------------
                    ST_READ: begin
                        if (scl_falling) begin
                            if (bit_cnt < 3'd8) begin
                                sda_o <= tx_byte[7 - bit_cnt];
                                bit_cnt <= bit_cnt + 1;
                            end else begin
                                // All bits sent, move to ACK bit handling
                                state <= ST_READ_ACK;
                            end
                        end
                    end
                    ST_READ_ACK: begin
                        if (scl_falling) begin
                            sda_o <= 1'b1;               // release for master ACK/NACK
                        end
                        if (scl_rising) begin
                            master_ack  <= filtered_sda; // 0 = ACK, 1 = NACK
                            // Increment pointer after every byte transmitted
                            pointer_reg <= pointer_reg + 1'b1;
                            if (master_ack == 1'b0) begin
                                // Master ACKs – send next byte
                                case (pointer_reg)
                                    8'h00: tx_byte <= reg0_o;
                                    8'h01: tx_byte <= reg1_o;
                                    8'h02: tx_byte <= reg2_o;
                                    8'h03: tx_byte <= reg3_o;
                                    8'h04: tx_byte <= reg4_i;
                                    8'h05: tx_byte <= reg5_i;
                                    8'h06: tx_byte <= reg6_i;
                                    8'h07: tx_byte <= reg7_i;
                                    default: tx_byte <= 8'h00;
                                endcase
                                bit_cnt <= 3'd0;
                                state   <= ST_READ;
                            end else begin
                                // Master NACK – stop transmitting
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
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
