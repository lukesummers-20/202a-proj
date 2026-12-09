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
    // 1. Synchronise and filter glitches on scl and sda_i
    // ------------------------------------------------------------
    // ---- synchronisers (2‑stage) ---------------------------------
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync_0 <= 1'b1;
            scl_sync_1 <= 1'b1;
            sda_sync_0 <= 1'b1;
            sda_sync_1 <= 1'b1;
        end else begin
            scl_sync_0 <= scl;
            scl_sync_1 <= scl_sync_0;
            sda_sync_0 <= sda_i;
            sda_sync_1 <= sda_sync_0;
        end
    end

    // ---- glitch filter (ignore changes < 5 clk cycles) ---------
    logic raw_scl; assign raw_scl = scl_sync_1;
    logic raw_sda; assign raw_sda = sda_sync_1;

    logic filtered_scl;
    logic filtered_sda;
    logic [2:0] scl_cnt, sda_cnt;

    // filter for scl
    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl <= 1'b1;
            scl_cnt      <= 3'd0;
        end else if (raw_scl != filtered_scl) begin
            if (scl_cnt == 3'd4) begin
                filtered_scl <= raw_scl;
                scl_cnt      <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
        end else begin
            scl_cnt <= 3'd0;
        end
    end

    // filter for sda
    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_sda <= 1'b1;
            sda_cnt      <= 3'd0;
        end else if (raw_sda != filtered_sda) begin
            if (sda_cnt == 3'd4) begin
                filtered_sda <= raw_sda;
                sda_cnt      <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end else begin
            sda_cnt <= 3'd0;
        end
    end

    // ---- edge detection -----------------------------------------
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

    wire scl_rising  =  filtered_scl && !prev_scl;
    wire scl_falling = !filtered_scl &&  prev_scl;
    wire sda_rising  =  filtered_sda && !prev_sda;
    wire sda_falling = !filtered_sda &&  prev_sda;

    // ------------------------------------------------------------
    // 2. State machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_WRITE,
        S_ACK_WRITE,
        S_READ,
        S_ACK_READ
    } state_t;

    state_t      state, next_state;
    logic [2:0]  bit_cnt;          // counts bits 0‑7
    logic [7:0]  rx_shift;        // shift register for received byte
    logic [7:0]  tx_shift;        // byte to be transmitted
    logic [7:0]  pointer;         // register pointer
    logic        pointer_set;     // true after the pointer byte was received
    logic        rw_flag;         // 0 = write, 1 = read (from address byte)
    logic        address_match;   // address equals 0x3C
    logic        master_ack;      // captured during ACK from master (read)
    logic        drive_o;         // 0 = pull SDA low, 1 = release

    // default drive_o is release
    assign sda_o = drive_o;

    // read‑only data selector
    logic [7:0] read_data;
    always_comb begin
        case (pointer)
            8'h00: read_data = reg0_o;
            8'h01: read_data = reg1_o;
            8'h02: read_data = reg2_o;
            8'h03: read_data = reg3_o;
            8'h04: read_data = reg4_i;
            8'h05: read_data = reg5_i;
            8'h06: read_data = reg6_i;
            8'h07: read_data = reg7_i;
            default: read_data = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // 3. Sequential logic (state transitions, counters, registers)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            drive_o        <= 1'b1;
            pointer        <= 8'd0;
            pointer_set    <= 1'b0;
            bit_cnt        <= 3'd0;
            rx_shift       <= 8'd0;
            tx_shift       <= 8'd0;
        end else begin
            // -----------------------------------------------------------------
            // START and STOP detection (asynchronous to clk)
            // -----------------------------------------------------------------
            if (sda_falling && filtered_scl) begin                 // START
                state       <= S_ADDR;
                bit_cnt     <= 3'd0;
                drive_o     <= 1'b1;      // release line
            end else if (sda_rising && filtered_scl) begin          // STOP
                state       <= S_IDLE;
                drive_o     <= 1'b1;
            end else begin
                // -----------------------------------------------------------------
                // Normal state machine operation
                // -----------------------------------------------------------------
                case (state)
                    S_IDLE: begin
                        drive_o <= 1'b1;
                    end

                    // ---------------------------------------------------------
                    // Receive address byte (MSB first)
                    // ---------------------------------------------------------
                    S_ADDR: begin
                        drive_o <= 1'b1;
                        if (scl_rising) begin
                            rx_shift <= {rx_shift[6:0], filtered_sda};
                            if (bit_cnt == 3'd7) begin
                                // finished receiving address byte
                                state   <= S_ACK_ADDR;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // ACK the address (pull low if addressed)
                    // ---------------------------------------------------------
                    S_ACK_ADDR: begin
                        // drive ACK during the low phase of the 9th clock
                        address_match = (rx_shift[7:1] == 7'h3C);
                        rw_flag       = rx_shift[0];
                        drive_o       = address_match ? 1'b0 : 1'b1; // pull low only if addressed
                        if (scl_rising) begin
                            // end of ACK bit
                            if (!address_match) begin
                                state <= S_IDLE;          // ignore everything until next START
                            end else if (rw_flag) begin
                                // READ transaction
                                pointer_set <= 1'b1;      // pointer unchanged, may have been set earlier
                                tx_shift    <= read_data; // load first byte to send
                                bit_cnt     <= 3'd0;
                                state       <= S_READ;
                            end else begin
                                // WRITE transaction
                                pointer_set <= 1'b0;      // next byte will be pointer
                                state       <= S_WRITE;
                            end
                            drive_o <= 1'b1;               // release after ACK
                        end
                    end

                    // ---------------------------------------------------------
                    // Receive a data byte (pointer or register data)
                    // ---------------------------------------------------------
                    S_WRITE: begin
                        drive_o <= 1'b1;
                        if (scl_rising) begin
                            rx_shift <= {rx_shift[6:0], filtered_sda};
                            if (bit_cnt == 3'd7) begin
                                state   <= S_ACK_WRITE;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // ACK after receiving a data byte
                    // ---------------------------------------------------------
                    S_ACK_WRITE: begin
                        drive_o <= 1'b0; // ACK by pulling low
                        if (scl_rising) begin
                            drive_o <= 1'b1; // release after ACK
                            // Store byte
                            if (!pointer_set) begin
                                pointer     <= rx_shift; // first byte = pointer
                                pointer_set <= 1'b1;
                            end else begin
                                // write to registers 0‑3 only
                                if (pointer[7:0] < 8'd4) begin
                                    case (pointer[1:0])
                                        2'd0: reg0_o <= rx_shift;
                                        2'd1: reg1_o <= rx_shift;
                                        2'd2: reg2_o <= rx_shift;
                                        2'd3: reg3_o <= rx_shift;
                                    endcase
                                end
                                // pointer increments (wrap automatically)
                                pointer <= pointer + 8'd1;
                            end
                            // prepare for next byte
                            bit_cnt <= 3'd0;
                            state   <= S_WRITE;
                        end
                    end

                    // ---------------------------------------------------------
                    // Transmit a data byte (read transaction)
                    // ---------------------------------------------------------
                    S_READ: begin
                        // drive data bit during low phase of each clock
                        drive_o <= tx_shift[7-bit_cnt];
                        if (scl_falling) begin
                            // nothing additional
                        end
                        if (scl_rising) begin
                            if (bit_cnt == 3'd7) begin
                                state   <= S_ACK_READ; // after last bit go to ACK from master
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // Receive ACK/NACK from master after a byte was sent
                    // ---------------------------------------------------------
                    S_ACK_READ: begin
                        drive_o <= 1'b1; // release line for master's ACK bit
                        if (scl_rising) begin
                            master_ack <= filtered_sda; // 0 = ACK, 1 = NACK
                            if (!master_ack) begin
                                // Master ACKs – continue with next byte
                                pointer   <= pointer + 8'd1;
                                tx_shift  <= read_data; // load next byte according to new pointer
                                bit_cnt   <= 3'd0;
                                state     <= S_READ;
                            end else begin
                                // NACK – wait for STOP (or repeated START)
                                state     <= S_IDLE;
                            end
                        end
                    end

                    default: begin
                        state   <= S_IDLE;
                        drive_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
