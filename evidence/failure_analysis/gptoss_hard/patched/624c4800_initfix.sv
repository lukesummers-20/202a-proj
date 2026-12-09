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
    // Glitch filter for async inputs (ignore pulses ≤4 clk cycles)
    // ------------------------------------------------------------
    localparam int GLITCH_THR = 4; // count to 4 → ignore, 5th changes state

    // synchronizers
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

    // filtered versions
    logic scl_filt, sda_filt;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            sda_filt <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            // SCL debounce
            if (scl_sync_1 == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                if (scl_cnt == GLITCH_THR) begin
                    scl_filt <= scl_sync_1;
                    scl_cnt  <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 1;
                end
            end
            // SDA debounce
            if (sda_sync_1 == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                if (sda_cnt == GLITCH_THR) begin
                    sda_filt <= sda_sync_1;
                    sda_cnt  <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 1;
                end
            end
        end
    end

    // edge detection on filtered signals
    logic scl_filt_d, sda_filt_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    logic scl_rising; assign scl_rising = ~scl_filt_d &  scl_filt;
    logic scl_falling; assign scl_falling = scl_filt_d & ~scl_filt;
    logic sda_rising; assign sda_rising = ~sda_filt_d &  sda_filt;
    logic sda_falling; assign sda_falling = sda_filt_d & ~sda_filt;

    // START / STOP detection (when SCL is high)
    logic start_cond; assign start_cond = scl_filt & sda_falling;
    logic stop_cond; assign stop_cond = scl_filt & sda_rising;

    // ------------------------------------------------------------
    // Register file (0..3) and pointer
    // ------------------------------------------------------------
    logic [7:0] reg_mem [0:3];
    logic [7:0] pointer;

    // ------------------------------------------------------------
    // FSM definition
    // ------------------------------------------------------------
    typedef enum logic [4:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_WRITE_PTR,
        S_WRITE_PTR_ACK,
        S_WRITE_DATA,
        S_WRITE_DATA_ACK,
        S_READ_DATA,
        S_ACK_MASTER,
        S_IGNORE
    } state_t;

    state_t state, next_state;

    // ------------------------------------------------------------
    // Misc registers
    // ------------------------------------------------------------
    logic [7:0] rx_shift;        // byte being received
    logic [7:0] tx_shift;        // byte being transmitted
    logic [2:0] bit_cnt;        // 0..7 for bits in a byte
    logic       rw_dir;          // 0 = write, 1 = read
    logic       master_ack;      // sampled ACK from master (low = ACK)

    // ------------------------------------------------------------
    // Helper: read from address space
    // ------------------------------------------------------------
    function automatic logic [7:0] read_from_addr (input logic [7:0] addr);
        case (addr[7:0])
            8'd0: read_from_addr = reg_mem[0];
            8'd1: read_from_addr = reg_mem[1];
            8'd2: read_from_addr = reg_mem[2];
            8'd3: read_from_addr = reg_mem[3];
            8'd4: read_from_addr = reg4_i;
            8'd5: read_from_addr = reg5_i;
            8'd6: read_from_addr = reg6_i;
            8'd7: read_from_addr = reg7_i;
            default: read_from_addr = 8'd0;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------
    always_comb begin
        // defaults
        next_state = state;
        // priority: reset, start, stop
        if (rst) begin
            next_state = S_IDLE;
        end else if (start_cond) begin
            next_state = S_ADDR;
        end else if (stop_cond) begin
            next_state = S_IDLE;
        end else begin
            unique case (state)
                S_IDLE: begin
                    // stay idle until a start
                end
                S_ADDR: begin
                    if (scl_rising) begin
                        // shift in data bit
                        if (bit_cnt == 3'd7) begin
                            next_state = S_ACK_ADDR;
                        end
                    end
                end
                S_ACK_ADDR: begin
                    if (scl_rising) begin
                        // address byte already in rx_shift
                        if (rx_shift[7:1] == 7'h3C) begin
                            rw_dir = rx_shift[0];
                            if (rw_dir) begin
                                // read transfer
                                next_state = S_READ_DATA;
                            end else begin
                                // write transfer
                                next_state = S_WRITE_PTR;
                            end
                        end else begin
                            // not our address → ignore further bus activity
                            next_state = S_IGNORE;
                        end
                    end
                end
                S_WRITE_PTR: begin
                    if (scl_rising) begin
                        if (bit_cnt == 3'd7) begin
                            next_state = S_WRITE_PTR_ACK;
                        end
                    end
                end
                S_WRITE_PTR_ACK: begin
                    if (scl_rising) begin
                        next_state = S_WRITE_DATA;
                    end
                end
                S_WRITE_DATA: begin
                    if (scl_rising) begin
                        if (bit_cnt == 3'd7) begin
                            next_state = S_WRITE_DATA_ACK;
                        end
                    end
                end
                S_WRITE_DATA_ACK: begin
                    if (scl_rising) begin
                        next_state = S_WRITE_DATA; // stay in data phase for next byte
                    end
                end
                S_READ_DATA: begin
                    // stay in read data until master NACK or STOP
                    // transition to ACK_MASTER after 8 bits have been sent
                    if (bit_cnt == 3'd8) begin
                        next_state = S_ACK_MASTER;
                    end
                end
                S_ACK_MASTER: begin
                    if (scl_rising) begin
                        if (master_ack) begin
                            // master ACKed → continue reading next byte
                            next_state = S_READ_DATA;
                        end else begin
                            // NACK → abort until next start
                            next_state = S_IDLE;
                        end
                    end
                end
                S_IGNORE: begin
                    // remain ignoring until a new START (handled above)
                end
                default: next_state = S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Sequential logic (state, counters, registers, data path)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            bit_cnt     <= 3'd0;
            rx_shift    <= 8'd0;
            tx_shift    <= 8'd0;
            pointer     <= 8'd0;
            master_ack  <= 1'b0;
            // registers 0‑3 left undefined (as required)
        end else begin
            state <= next_state;

            // default counter actions
            if (state == S_ADDR || state == S_WRITE_PTR || state == S_WRITE_DATA) begin
                if (scl_rising) begin
                    // shift in received bit
                    rx_shift <= {rx_shift[6:0], sda_filt};
                    bit_cnt  <= bit_cnt + 1'b1;
                end
            end

            // ACK address – pull SDA low (handled in output logic)
            // ACK after pointer byte
            if (state == S_WRITE_PTR_ACK) begin
                if (scl_rising) begin
                    pointer <= rx_shift;          // store pointer
                    bit_cnt <= 3'd0;
                end
            end

            // ACK after data byte – store data & increment pointer
            if (state == S_WRITE_DATA_ACK) begin
                if (scl_rising) begin
                    // write to registers 0‑3 if address falls in that range
                    if (pointer[7:0] < 8'd4) begin
                        reg_mem[pointer[1:0]] <= rx_shift;
                    end
                    // increment pointer (wrap automatically)
                    pointer <= pointer + 1'b1;
                    bit_cnt <= 3'd0;
                end
            end

            // READ_DATA – transmit bits
            if (state == S_READ_DATA) begin
                // load new byte when we just entered the state (bit_cnt==0)
                if (bit_cnt == 3'd0 && scl_falling) begin
                    tx_shift <= read_from_addr(pointer);
                end
                // shift after each rising edge (bit has been sampled by master)
                if (scl_rising) begin
                    tx_shift <= {tx_shift[6:0], 1'b0};
                    bit_cnt  <= bit_cnt + 1'b1;
                end
            end

            // Transition from READ_DATA to ACK_MASTER after 8 bits
            if (state == S_READ_DATA && bit_cnt == 3'd8 && scl_falling) begin
                // prepare to sample master's ACK on next rising edge
                // sda_o will be released (handled in output logic)
            end

            // Sample master ACK
            if (state == S_ACK_MASTER) begin
                if (scl_rising) begin
                    master_ack <= (sda_filt == 1'b0); // low = ACK
                    if (master_ack) begin
                        pointer <= pointer + 1'b1; // advance pointer for next byte
                        bit_cnt <= 3'd0;          // reset bit counter for next byte
                    end
                end
            end

            // If we ever fall back to idle (e.g., due to STOP) ensure counters cleared
            if (next_state == S_IDLE) begin
                bit_cnt <= 3'd0;
            end
        end
    end

    // ------------------------------------------------------------
    // Output driver for SDA (open‑drain)
    // ------------------------------------------------------------
    // sda_o is driven low only in explicit ACK states, otherwise
    // it either holds the data bit during a read transfer or is released.
    always_comb begin
        // default release
        sda_o = 1'b1;

        unique case (state)
            S_ACK_ADDR,
            S_WRITE_PTR_ACK,
            S_WRITE_DATA_ACK: sda_o = 1'b0; // ACK bit (pull low)

            S_READ_DATA: begin
                // during the 8 data bits we drive the current MSB
                if (bit_cnt < 3'd8) begin
                    sda_o = tx_shift[7];
                end else begin
                    sda_o = 1'b1; // after byte finished, release for ACK pulse
                end
            end

            default: sda_o = 1'b1; // released
        endcase
    end

    // ------------------------------------------------------------
    // Register file outputs
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

endmodule
