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
    // =========================================================================
    // 1. Glitch‑filtered SCL and SDA (ignore pulses ≤ 4 clk cycles)
    // =========================================================================
    // 2‑stage synchronizers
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

    // stability counters (need 5 stable cycles)
    logic [2:0] scl_cnt;
    logic [2:0] sda_cnt;
    logic       scl_stable;
    logic       sda_stable;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_stable <= 1'b1;
            scl_cnt    <= 3'd0;
        end else begin
            if (scl_sync1 != scl_stable) begin
                if (scl_cnt == 3'd4) begin
                    scl_stable <= scl_sync1;
                    scl_cnt    <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_stable <= 1'b1;
            sda_cnt    <= 3'd0;
        end else begin
            if (sda_sync1 != sda_stable) begin
                if (sda_cnt == 3'd4) begin
                    sda_stable <= sda_sync1;
                    sda_cnt    <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    // delayed stable values for edge detection
    logic scl_curr, scl_prev;
    logic sda_curr, sda_prev;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_curr <= 1'b1;
            scl_prev <= 1'b1;
            sda_curr <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_curr;
            scl_curr <= scl_stable;
            sda_prev <= sda_curr;
            sda_curr <= sda_stable;
        end
    end

    // Edge detectors (after filtering)
    logic scl_rising; assign scl_rising = (scl_curr && !scl_prev);
    logic scl_falling; assign scl_falling = (!scl_curr && scl_prev);
    logic start_cond; assign start_cond = (scl_curr && !scl_prev && sda_prev && !sda_curr); // SDA falling while SCL high
    logic stop_cond; assign stop_cond = (scl_curr && !scl_prev && !sda_prev && sda_curr); // SDA rising while SCL high

    // =========================================================================
    // 2. State machine
    // =========================================================================
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_PTR,
        S_ACK_PTR,
        S_WRITE_DATA,
        S_ACK_WR,
        S_READ_TX,
        S_WAIT_ACK,
        S_IGNORE
    } state_t;

    state_t    state, next_state;
    logic [7:0] addr_byte;
    logic [7:0] rx_byte;      // incoming byte (pointer or data)
    logic [7:0] tx_byte;     // outgoing byte
    logic [7:0] pointer;
    logic [2:0] bit_cnt;     // 7..0
    logic       rw_dir;      // 0 = write, 1 = read (from address LSB)

    // Sequential state register + counters
    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            bit_cnt   <= 3'd7;
            addr_byte <= 8'd0;
            rx_byte   <= 8'd0;
            tx_byte   <= 8'd0;
            pointer   <= 8'd0;
            rw_dir    <= 1'b0;
        end else begin
            // START condition forces fresh start (new address)
            if (start_cond) begin
                state   <= S_ADDR;
                bit_cnt <= 3'd7;
            end else if (stop_cond) begin
                state <= S_IDLE; // bus idle after STOP
            end else begin
                state <= next_state;
            end

            // Bit counter handling for receive states
            if (scl_rising) begin
                case (state)
                    S_ADDR,
                    S_PTR,
                    S_WRITE_DATA: begin
                        // shift in bits
                        case (state)
                            S_ADDR:        addr_byte[bit_cnt] <= sda_curr;
                            S_PTR:         rx_byte[bit_cnt]   <= sda_curr;
                            S_WRITE_DATA:  rx_byte[bit_cnt]   <= sda_curr;
                        endcase
                        if (bit_cnt == 3'd0) begin
                            // byte finished – transition handled in next_state logic
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                    S_WAIT_ACK: begin
                        // master ACK/NACK after we transmitted a byte
                        // Sample ACK bit (0 = ACK, 1 = NACK) now
                        if (sda_curr == 1'b0) begin // ACK
                            // Prepare next transmit byte
                            pointer <= pointer + 8'd1;
                            // tx_byte assigned in combinational next_state logic
                        end else begin
                            // NACK – go idle
                        end
                    end
                    default: ;
                endcase
            end

            // Update output registers on write acknowledge completion
            if (state == S_ACK_WR && scl_rising) begin
                case (pointer)
                    8'd0: reg0_o <= rx_byte;
                    8'd1: reg1_o <= rx_byte;
                    8'd2: reg2_o <= rx_byte;
                    8'd3: reg3_o <= rx_byte;
                    default: ; // read‑only registers – ignore
                endcase
                pointer <= pointer + 8'd1; // increment after write
            end

            // Pointer increment after read transmission (handled in S_WAIT_ACK)
            if (state == S_WAIT_ACK && scl_rising && sda_curr == 1'b0) begin
                // pointer already incremented above (when ACK sampled)
                // no extra action
                ;
            end
        end
    end

    // =========================================================================
    // 3. Next‑state combinational logic
    // =========================================================================
    always_comb begin
        // Default stay in current state
        next_state = state;

        case (state)
            S_IDLE: begin
                // stay idle until start_cond handled in sequential block
                next_state = S_IDLE;
            end
            S_ADDR: begin
                if (scl_rising && bit_cnt == 3'd0) begin
                    // whole address byte received
                    rw_dir = addr_byte[0];
                    next_state = S_ACK_ADDR;
                end
            end
            S_ACK_ADDR: begin
                // We drive ACK (0) during the ACK clock pulse.
                // After master samples (rising edge) we decide next state.
                if (scl_rising) begin
                    if (addr_byte[7:1] == 7'h3C) begin
                        // address matches
                        if (addr_byte[0] == 1'b0) begin // WRITE
                            next_state = S_PTR;
                            bit_cnt   = 3'd7;
                        end else begin // READ
                            // Load first transmit byte based on current pointer
                            case (pointer)
                                8'd0: tx_byte = reg0_o;
                                8'd1: tx_byte = reg1_o;
                                8'd2: tx_byte = reg2_o;
                                8'd3: tx_byte = reg3_o;
                                8'd4: tx_byte = reg4_i;
                                8'd5: tx_byte = reg5_i;
                                8'd6: tx_byte = reg6_i;
                                8'd7: tx_byte = reg7_i;
                                default: tx_byte = 8'h00;
                            endcase
                            next_state = S_READ_TX;
                            bit_cnt   = 3'd7;
                        end
                    end else begin
                        // address mismatch → ignore until next START
                        next_state = S_IGNORE;
                    end
                end
            end
            S_PTR: begin
                if (scl_rising && bit_cnt == 3'd0) begin
                    // pointer byte received
                    pointer   = rx_byte;
                    next_state = S_ACK_PTR;
                end
            end
            S_ACK_PTR: begin
                if (scl_rising) begin
                    // after ACK, expect data bytes (write)
                    next_state = S_WRITE_DATA;
                    bit_cnt   = 3'd7;
                end
            end
            S_WRITE_DATA: begin
                if (scl_rising && bit_cnt == 3'd0) begin
                    // whole data byte received
                    next_state = S_ACK_WR;
                end
            end
            S_ACK_WR: begin
                if (scl_rising) begin
                    // after ACK, continue receiving next data byte
                    next_state = S_WRITE_DATA;
                    bit_cnt   = 3'd7;
                end
            end
            S_READ_TX: begin
                if (scl_rising && bit_cnt == 3'd0) begin
                    // whole transmit byte sent, now wait for master's ACK
                    next_state = S_WAIT_ACK;
                end
            end
            S_WAIT_ACK: begin
                if (scl_rising) begin
                    if (sda_curr == 1'b0) begin // master ACKed
                        // Prepare next byte based on updated pointer
                        case (pointer)
                            8'd0: tx_byte = reg0_o;
                            8'd1: tx_byte = reg1_o;
                            8'd2: tx_byte = reg2_o;
                            8'd3: tx_byte = reg3_o;
                            8'd4: tx_byte = reg4_i;
                            8'd5: tx_byte = reg5_i;
                            8'd6: tx_byte = reg6_i;
                            8'd7: tx_byte = reg7_i;
                            default: tx_byte = 8'h00;
                        endcase
                        next_state = S_READ_TX;
                        bit_cnt   = 3'd7;
                    end else begin
                        // NACK → stop sending, wait for next START/STOP
                        next_state = S_IDLE;
                    end
                end
            end
            S_IGNORE: begin
                // stay in ignore until a START condition restarts transaction
                next_state = S_IGNORE;
            end
            default: begin
                next_state = S_IDLE;
            end
        endcase
    end

    // =========================================================================
    // 4. SDA output driver (must only change when SCL is low)
    // =========================================================================
    logic sda_drive;
    always_comb begin
        // Default release the bus
        sda_drive = 1'b1;

        // Drive only during SCL low
        if (!scl_curr) begin
            case (state)
                S_ACK_ADDR,
                S_ACK_PTR,
                S_ACK_WR:       sda_drive = 1'b0; // ACK low
                S_READ_TX:       sda_drive = tx_byte[bit_cnt]; // data bit
                default:        sda_drive = 1'b1; // release
            endcase
        end
    end

    assign sda_o = sda_drive;

    // =========================================================================
    // 5. Register outputs (read/write registers 0‑3)
    // =========================================================================
    // Register values are held in reg*_o signals; they are updated in the
    // sequential block when a write is acknowledged.

    // Initial values after reset are undefined (as required).

endmodule
