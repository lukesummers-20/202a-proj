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
    // Synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic scl_sync0, scl_sync1, scl_sync2;
    logic sda_i_sync0, sda_i_sync1, sda_i_sync2;

    always_ff @(posedge clk) begin
        scl_sync0   <= scl;
        scl_sync1   <= scl_sync0;
        scl_sync2   <= scl_sync1;
        sda_i_sync0 <= sda_i;
        sda_i_sync1 <= sda_i_sync0;
        sda_i_sync2 <= sda_i_sync1;
    end

    logic sync_scl; assign sync_scl = scl_sync2;
    logic sync_sda_i; assign sync_sda_i = sda_i_sync2;

    // ------------------------------------------------------------
    // Edge detection
    // ------------------------------------------------------------
    logic prev_scl, prev_sda_i;
    always_ff @(posedge clk) begin
        prev_scl   <= sync_scl;
        prev_sda_i <= sync_sda_i;
    end

    logic scl_rising; assign scl_rising = sync_scl && !prev_scl;
    logic scl_falling; assign scl_falling = !sync_scl &&  prev_scl;

    // START: SDA falls while SCL is high
    // STOP : SDA rises while SCL is high
    logic start_cond; assign start_cond = sync_scl && ( prev_sda_i && !sync_sda_i );
    logic stop_cond; assign stop_cond = sync_scl && ( !prev_sda_i &&  sync_sda_i );

    // ------------------------------------------------------------
    // Internal registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,          // receiving address byte
        S_ACK_ADDR,      // ACK after address
        S_WRITE_PTR,     // receiving pointer byte (write direction)
        S_ACK_PTR,       // ACK after pointer
        S_WRITE_DATA,    // receiving data bytes (write direction)
        S_ACK_DATA,     // ACK after data byte
        S_READ_DATA,    // transmitting data bits (read direction)
        S_WAIT_MASTER_ACK // waiting for master ACK/NACK after read byte
    } state_t;

    state_t state, next_state;

    // Counters and registers
    logic [2:0] bit_cnt;                // 0..7 for bits within a byte
    logic [7:0] shift_reg;              // received byte (address, ptr or data)
    logic [7:0] tx_byte;                 // byte being transmitted in read mode
    logic [7:0] pointer;                // 8‑bit register pointer
    logic       master_ack;             // sampled ACK from master (0 = ACK)
    logic [7:0] reg_mem [0:3];          // internal read/write registers

    // ------------------------------------------------------------
    // Helper function: select byte to transmit based on pointer
    // ------------------------------------------------------------
    function automatic logic [7:0] get_tx_byte (input logic [7:0] ptr);
        case (ptr)
            8'd0:   get_tx_byte = reg_mem[0];
            8'd1:   get_tx_byte = reg_mem[1];
            8'd2:   get_tx_byte = reg_mem[2];
            8'd3:   get_tx_byte = reg_mem[3];
            8'd4:   get_tx_byte = reg4_i;
            8'd5:   get_tx_byte = reg5_i;
            8'd6:   get_tx_byte = reg6_i;
            8'd7:   get_tx_byte = reg7_i;
            default:get_tx_byte = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // State transition and sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            sda_o        <= 1'b1;           // released
            bit_cnt      <= 3'd0;
            shift_reg    <= 8'd0;
            pointer      <= 8'd0;
            tx_byte      <= 8'd0;
            master_ack   <= 1'b1;
            // registers left unspecified after reset (X)
        end else begin
            // Default: stay in current state
            next_state = state;

            // Global START / STOP handling (takes precedence)
            if (start_cond) begin
                next_state = S_ADDR;
                bit_cnt   = 3'd0;
                shift_reg = 8'd0;
                sda_o     = 1'b1;
            end else if (stop_cond) begin
                next_state = S_IDLE;
                sda_o      = 1'b1;
            end else begin
                case (state)
                    // ------------------------------------------------
                    S_IDLE: begin
                        // Remain idle, waiting for START (already handled)
                    end
                    // ------------------------------------------------
                    S_ADDR: begin
                        if (scl_rising) begin
                            shift_reg[7-bit_cnt] <= sync_sda_i;
                            if (bit_cnt == 3'd7) begin
                                next_state = S_ACK_ADDR;
                            end else begin
                                bit_cnt = bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_ADDR: begin
                        // Drive ACK low during the low phase of the 9th clock
                        if (scl_falling) begin
                            // address matches 0x3C ?   (7‑bit address)
                            if (shift_reg[7:1] == 7'h3C)
                                sda_o <= 1'b0;      // ACK
                            else
                                sda_o <= 1'b1;      // NACK (line released)
                        end else if (scl_rising) begin
                            // Release line after ACK bit
                            sda_o <= 1'b1;
                            if (shift_reg[7:1] == 7'h3C) begin
                                if (shift_reg[0] == 1'b0) begin
                                    // Write direction
                                    next_state = S_WRITE_PTR;
                                end else begin
                                    // Read direction
                                    // Prepare first transmit byte (pointer unchanged)
                                    tx_byte  = get_tx_byte(pointer);
                                    bit_cnt  = 3'd0;
                                    next_state = S_READ_DATA;
                                end
                            end else begin
                                // Address mismatch: ignore until next START
                                next_state = S_IDLE;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_WRITE_PTR: begin
                        if (scl_rising) begin
                            shift_reg[7-bit_cnt] <= sync_sda_i;
                            if (bit_cnt == 3'd7) begin
                                pointer   = shift_reg; // store pointer
                                next_state = S_ACK_PTR;
                            end else begin
                                bit_cnt = bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_PTR: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0; // ACK for pointer byte
                        end else if (scl_rising) begin
                            sda_o <= 1'b1;
                            // Ready for data bytes
                            bit_cnt   = 3'd0;
                            shift_reg = 8'd0;
                            next_state = S_WRITE_DATA;
                        end
                    end
                    // ------------------------------------------------
                    S_WRITE_DATA: begin
                        if (scl_rising) begin
                            shift_reg[7-bit_cnt] <= sync_sda_i;
                            if (bit_cnt == 3'd7) begin
                                // Store byte if pointer inside 0‑3
                                if (pointer[7:2] == 2'b00) begin
                                    reg_mem[pointer[1:0]] <= shift_reg;
                                end
                                // Increment pointer (wrap automatically)
                                pointer = pointer + 1'b1;
                                next_state = S_ACK_DATA;
                            end else begin
                                bit_cnt = bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_DATA: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0; // ACK after data byte
                        end else if (scl_rising) begin
                            sda_o <= 1'b1;
                            // Continue receiving further data bytes
                            bit_cnt   = 3'd0;
                            shift_reg = 8'd0;
                            next_state = S_WRITE_DATA;
                        end
                    end
                    // ------------------------------------------------
                    S_READ_DATA: begin
                        if (scl_falling) begin
                            // Drive the current data bit (0 = pull low, 1 = release)
                            sda_o <= tx_byte[7-bit_cnt] ? 1'b1 : 1'b0;
                            if (bit_cnt == 3'd7) begin
                                // Last data bit transmitted; increment pointer now
                                pointer = pointer + 1'b1;
                                next_state = S_WAIT_MASTER_ACK;
                            end else begin
                                bit_cnt = bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_WAIT_MASTER_ACK: begin
                        // Release line during ACK bit
                        sda_o <= 1'b1;
                        if (scl_rising) begin
                            master_ack <= sync_sda_i; // 0 = ACK, 1 = NACK
                        end else if (scl_falling) begin
                            // After master has driven ACK/NACK, decide next action
                            if (master_ack == 1'b0) begin
                                // Master ACKed, send next byte
                                tx_byte = get_tx_byte(pointer);
                                bit_cnt = 3'd0;
                                next_state = S_READ_DATA;
                            end else begin
                                // NACK -> end of transfer
                                next_state = S_IDLE;
                            end
                        end
                    end
                    default: begin
                        // Should never happen; return to idle
                        next_state = S_IDLE;
                        sda_o      = 1'b1;
                    end
                endcase
            end

            // Update state at end of cycle
            state <= next_state;
        end
    end

    // ------------------------------------------------------------
    // Drive output registers
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];
    // sda_o already driven in sequential block
endmodule
