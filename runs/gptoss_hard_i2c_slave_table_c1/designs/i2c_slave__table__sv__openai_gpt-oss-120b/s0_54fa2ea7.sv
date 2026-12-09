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
    // --------------------------------------------------------
    // 1.  Synchronisers + 4‑cycle debounce filter for SCL/SDA
    // --------------------------------------------------------
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;

    always_ff @(posedge clk) begin
        scl_sync_0 <= scl;
        scl_sync_1 <= scl_sync_0;
        sda_sync_0 <= sda_i;
        sda_sync_1 <= sda_sync_0;
    end

    // Debounce counters (ignore pulses ≤4 clk cycles)
    logic [2:0] scl_cnt;
    logic [2:0] sda_cnt;
    logic       scl_filt;
    logic       sda_filt;

    // SCL filter
    always_ff @(posedge clk) begin
        if (scl_sync_1 == scl_filt) begin
            scl_cnt <= 3'd0;
        end else begin
            scl_cnt <= scl_cnt + 3'd1;
            if (scl_cnt == 3'd4) scl_filt <= scl_sync_1;
        end
    end

    // SDA filter
    always_ff @(posedge clk) begin
        if (sda_sync_1 == sda_filt) begin
            sda_cnt <= 3'd0;
        end else begin
            sda_cnt <= sda_cnt + 3'd1;
            if (sda_cnt == 3'd4) sda_filt <= sda_sync_1;
        end
    end

    // --------------------------------------------------------
    // 2.  Edge detection (all in clk domain)
    // --------------------------------------------------------
    logic scl_filt_d, sda_filt_d;
    always_ff @(posedge clk) begin
        scl_filt_d <= scl_filt;
        sda_filt_d <= sda_filt;
    end

    wire scl_rising  =  scl_filt && !scl_filt_d;
    wire scl_falling = !scl_filt &&  scl_filt_d;
    wire sda_rising  =  sda_filt && !sda_filt_d;
    wire sda_falling = !sda_filt &&  sda_filt_d;

    // --------------------------------------------------------
    // 3.  START / STOP detection
    // --------------------------------------------------------
    wire start_cond = scl_filt && sda_falling; // SDA falls while SCL high
    wire stop_cond  = scl_filt && sda_rising;  // SDA rises while SCL high

    // --------------------------------------------------------
    // 4.  Register file (internal storage for 0‑3)
    // --------------------------------------------------------
    logic [7:0] reg0, reg1, reg2, reg3;

    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // --------------------------------------------------------
    // 5.  Main state machine
    // --------------------------------------------------------
    typedef enum logic [3:0] {
        SM_IDLE,          // waiting for START
        SM_ADDR,          // receiving address byte
        SM_ADDR_ACK,      // ACK/NACK of address
        SM_PTR,           // receiving register pointer (write direction)
        SM_PTR_ACK,       // ACK after pointer byte
        SM_WRITE,         // receiving data byte to write
        SM_WRITE_ACK,     // ACK after write data
        SM_READ,          // transmitting data byte (read direction)
        SM_READ_ACK       // waiting for master ACK/NACK after a read byte
    } sm_t;

    sm_t        state, nxt_state;
    logic [2:0] bitcnt;          // 0‑7, position within a byte
    logic [7:0] rx_shift;        // shift register for incoming byte
    logic [7:0] tx_shift;        // shift register for outgoing byte
    logic [7:0] ptr;             // register pointer (8‑bit)
    logic       rw_dir;          // 0 = write, 1 = read (direction bit of address)
    logic       address_match;  // flag: address = 0x3C

    // -----------------------------------------------------------------
    // Next‑state combinatorial logic
    // -----------------------------------------------------------------
    always_comb begin
        nxt_state = state;
        case (state)
            SM_IDLE: begin
                if (start_cond) nxt_state = SM_ADDR;
            end
            SM_ADDR: begin
                if (bitcnt == 3'd7 && scl_rising) nxt_state = SM_ADDR_ACK;
            end
            SM_ADDR_ACK: begin
                // after driving ACK (on falling edge) we wait for rising edge
                if (scl_rising) begin
                    nxt_state = (address_match) ?
                                   (rw_dir ? SM_READ : SM_PTR) :
                                   SM_IDLE;
                end
            end
            SM_PTR: begin
                if (bitcnt == 3'd7 && scl_rising) nxt_state = SM_PTR_ACK;
            end
            SM_PTR_ACK: begin
                if (scl_rising) nxt_state = SM_WRITE;
            end
            SM_WRITE: begin
                if (bitcnt == 3'd7 && scl_rising) nxt_state = SM_WRITE_ACK;
            end
            SM_WRITE_ACK: begin
                if (scl_rising) nxt_state = SM_WRITE; // stay in write for next byte
            end
            SM_READ: begin
                if (bitcnt == 3'd7 && scl_falling) nxt_state = SM_READ_ACK;
            end
            SM_READ_ACK: begin
                if (scl_rising) begin
                    // master ACK/NACK sampled on rising edge of SCL
                    nxt_state = (sda_filt == 1'b0) ? SM_READ : SM_IDLE;
                end
            end
            default: nxt_state = SM_IDLE;
        endcase

        // STOP condition aborts any ongoing transaction
        if (stop_cond) nxt_state = SM_IDLE;
    end

    // -----------------------------------------------------------------
    // Sequential logic (state register, counters, shifts, registers)
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= SM_IDLE;
            sda_o       <= 1'b1;          // released
            bitcnt      <= 3'd0;
            rx_shift    <= 8'd0;
            tx_shift    <= 8'd0;
            ptr         <= 8'd0;
            rw_dir      <= 1'b0;
            address_match <= 1'b0;
            // internal regs retain value (unspecified after reset)
        end else begin
            // Default: keep sda_o released unless we deliberately drive it
            if (state != SM_ADDR_ACK && state != SM_PTR_ACK &&
                state != SM_WRITE_ACK && state != SM_READ_ACK)
                sda_o <= 1'b1;

            // State transition
            state <= nxt_state;

            // --------------------------------------------------------
            // Bit counter handling (only when clock edge is relevant)
            // --------------------------------------------------------
            case (state)
                SM_ADDR, SM_PTR, SM_WRITE: begin
                    if (scl_rising) begin
                        bitcnt <= bitcnt + 3'd1;
                        // Shift incoming bit (MSB first)
                        rx_shift <= {rx_shift[6:0], sda_filt};
                    end
                end
                SM_READ: begin
                    if (scl_falling) begin
                        // Drive next data bit on falling edge
                        sda_o <= tx_shift[7];
                        tx_shift <= {tx_shift[6:0], 1'b0};
                        bitcnt <= bitcnt + 3'd1;
                    end
                end
                default: begin
                    // Reset counter when entering a new byte-oriented state
                    if (state != nxt_state) bitcnt <= 3'd0;
                end
            endcase

            // --------------------------------------------------------
            // Actions on specific states / edges
            // --------------------------------------------------------
            // --- Address byte received ---
            if (state == SM_ADDR_ACK && scl_falling) begin
                address_match <= (rx_shift[7:1] == 7'h3C);
                rw_dir        <= rx_shift[0];
                // Drive ACK if address matches, otherwise NACK
                sda_o <= (rx_shift[7:1] == 7'h3C) ? 1'b0 : 1'b1;
            end
            // Release ACK after master samples it
            if (state == SM_ADDR_ACK && scl_rising) begin
                sda_o <= 1'b1;
            end

            // --- Pointer byte received ---
            if (state == SM_PTR_ACK && scl_falling) begin
                sda_o <= 1'b0; // ACK pointer
                ptr   <= rx_shift; // store received pointer
            end
            if (state == SM_PTR_ACK && scl_rising) begin
                sda_o <= 1'b1; // release
            end

            // --- Write data byte received ---
            if (state == SM_WRITE_ACK && scl_falling) begin
                sda_o <= 1'b0; // ACK data
                // Store to internal registers 0‑3 if pointer in range
                case (ptr)
                    8'd0: reg0 <= rx_shift;
                    8'd1: reg1 <= rx_shift;
                    8'd2: reg2 <= rx_shift;
                    8'd3: reg3 <= rx_shift;
                    default: ; // writes to read‑only or undefined addresses are ignored
                endcase
                // Increment pointer (wrap at 255)
                ptr <= ptr + 8'd1;
            end
            if (state == SM_WRITE_ACK && scl_rising) begin
                sda_o <= 1'b1; // release after ACK bit
            end

            // --- Prepare next byte for read transaction ---
            if (state == SM_READ && bitcnt == 3'd0 && scl_falling) begin
                // Load tx_shift according to current pointer
                case (ptr)
                    8'd0: tx_shift <= reg0;
                    8'd1: tx_shift <= reg1;
                    8'd2: tx_shift <= reg2;
                    8'd3: tx_shift <= reg3;
                    8'd4: tx_shift <= reg4_i;
                    8'd5: tx_shift <= reg5_i;
                    8'd6: tx_shift <= reg6_i;
                    8'd7: tx_shift <= reg7_i;
                    default: tx_shift <= 8'h00;
                endcase
                // First bit will be driven on this falling edge (handled above)
            end

            // --- After transmitting 8 bits, prepare for master's ACK/NACK ---
            if (state == SM_READ_ACK && scl_rising) begin
                // Sample master's ACK (0 = ACK, 1 = NACK)
                // Pointer already advanced if ACK was received
                if (sda_filt == 1'b0) begin
                    // Master ACKed: advance pointer for next byte
                    ptr <= ptr + 8'd1;
                end else begin
                    // NACK: will go idle on next cycle (handled by nxt_state)
                end
            end

            // --- STOP condition handling (asynchronous to state) ---
            if (stop_cond) begin
                sda_o <= 1'b1; // release line
            end
        end
    end

endmodule
