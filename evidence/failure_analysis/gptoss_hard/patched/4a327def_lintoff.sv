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
    //=============================================================
    // 1. Glitch‑filtered SCL and SDA
    //=============================================================
    // Synchronise async inputs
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

    // 5‑cycle debounce (ignore pulses ≤4 cycles)
    logic [2:0] cnt_scl, cnt_sda;
    logic       scl_f,   sda_f;      // filtered stable levels
    always_ff @(posedge clk) begin
        if (rst) begin
            cnt_scl <= 3'd0;
            scl_f   <= 1'b1;
        end else if (scl_sync1 == scl_f) begin
            cnt_scl <= 3'd0;
        end else if (cnt_scl == 3'd4) begin
            scl_f   <= scl_sync1;
            cnt_scl <= 3'd0;
        end else begin
            cnt_scl <= cnt_scl + 3'd1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cnt_sda <= 3'd0;
            sda_f   <= 1'b1;
        end else if (sda_sync1 == sda_f) begin
            cnt_sda <= 3'd0;
        end else if (cnt_sda == 3'd4) begin
            sda_f   <= sda_sync1;
            cnt_sda <= 3'd0;
        end else begin
            cnt_sda <= cnt_sda + 3'd1;
        end
    end

    // Edge detection on filtered signals
    logic scl_f_prev, sda_f_prev;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f_prev <= 1'b1;
            sda_f_prev <= 1'b1;
        end else begin
            scl_f_prev <= scl_f;
            sda_f_prev <= sda_f;
        end
    end
    wire scl_rising =  scl_f && !scl_f_prev;
    wire scl_falling = !scl_f &&  scl_f_prev;
    wire sda_rising =  sda_f && !sda_f_prev;
    wire sda_falling = !sda_f &&  sda_f_prev;

    // START/STOP detection (START: SDA falls while SCL high, STOP: SDA rises while SCL high)
    wire start_cond = sda_falling && scl_f;
    wire stop_cond  = sda_rising  && scl_f;

    //=============================================================
    // 2. State machine definition
    //=============================================================
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,          // receiving address byte
        ST_ACK_ADDR,      // ACK after address
        ST_WR_PTR,        // receive register pointer (write)
        ST_ACK_WR_PTR,
        ST_WR_DATA,       // receive data bytes (write)
        ST_ACK_WR_DATA,
        ST_RD_DATA,       // transmit data bytes (read)
        ST_ACK_RD_DATA,   // sample master ACK after transmitted byte
        ST_IGNORE         // address mismatch – ignore until next START
    } state_t;

    state_t state, next_state;

    // Direction (0 = write, 1 = read) after address match
    logic dir;               // valid only when address matched
    logic addr_match;        // address = 0x3C ?
    logic [7:0] pointer;     // register pointer
    logic [2:0] bitcnt;      // 0..7 for bits within a byte
    logic [7:0] rx_shift;    // shift register for incoming byte
    logic [7:0] tx_shift;    // shift register for outgoing byte

    //=============================================================
    // 3. Register storage (RW registers 0‑3)
    //=============================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (state == ST_ACK_WR_DATA && scl_falling) begin
            // write completes during ACK period
            unique case (pointer)
                8'h00: reg0_o <= rx_shift;
                8'h01: reg1_o <= rx_shift;
                8'h02: reg2_o <= rx_shift;
                8'h03: reg3_o <= rx_shift;
                default: ; // read‑only or undefined – ignore
            endcase
        end
    end

    //=============================================================
    // 4. Helper function: read data for a given pointer
    //=============================================================
    function automatic logic [7:0] read_data(input logic [7:0] ptr);
        unique case (ptr)
            8'h00:   read_data = reg0_o;
            8'h01:   read_data = reg1_o;
            8'h02:   read_data = reg2_o;
            8'h03:   read_data = reg3_o;
            8'h04:   read_data = reg4_i;
            8'h05:   read_data = reg5_i;
            8'h06:   read_data = reg6_i;
            8'h07:   read_data = reg7_i;
            default: read_data = 8'h00;
        endcase
    endfunction

    //=============================================================
    // 5. Main sequential state transition
    //=============================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= ST_IDLE;
            sda_o      <= 1'b1;
            dir        <= 1'b0;
            addr_match <= 1'b0;
            pointer    <= 8'h00;
            bitcnt     <= 3'd0;
            rx_shift   <= 8'h00;
            tx_shift   <= 8'h00;
        end else begin
            // Detect START at any time – it aborts current activity
            if (start_cond) begin
                state      <= ST_ADDR;
                sda_o      <= 1'b1;      // release line
                bitcnt     <= 3'd0;
                addr_match <= 1'b0;
            end else if (stop_cond) begin
                // STOP does not alter pointer; just go idle
                state <= ST_IDLE;
                sda_o <= 1'b1;
            end else begin
                // Normal state machine progression
                state <= next_state;
                // sda_o changes only while SCL is low
                if (scl_falling) begin
                    case (state)
                        ST_ACK_ADDR:   sda_o <= addr_match ? 1'b0 : 1'b1; // ACK if address matches
                        ST_ACK_WR_PTR,
                        ST_ACK_WR_DATA: sda_o <= 1'b0;                // always ACK for writes
                        ST_RD_DATA:   sda_o <= tx_shift[7-bitcnt];     // drive data bit
                        ST_ACK_RD_DATA: sda_o <= 1'b1;                // release for master's ACK
                        default: ; // keep previous value
                    endcase
                end
                // Capture master's ACK after we transmitted a byte
                if (state == ST_ACK_RD_DATA && scl_rising) begin
                    // Master ACK = 0 (pulls low); NACK = 1 (releases)
                    if (sda_f == 1'b0) begin
                        // ACK → continue reading
                        // No action; next_state will load next byte
                    end else begin
                        // NACK → go idle, wait for next START
                    end
                end
                // Shift operations on SCL rising edge
                if (scl_rising) begin
                    case (state)
                        ST_ADDR,
                        ST_WR_PTR,
                        ST_WR_DATA: begin
                            // shift in received bit
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0; // will move to ACK state next cycle
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                        ST_RD_DATA: begin
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    //=============================================================
    // 6. Next‑state logic (combinatorial)
    //=============================================================
    always_comb begin
        // Default stays in current state
        next_state = state;
        case (state)
            ST_IDLE: begin
                // stay idle until start condition (handled in sequential block)
                next_state = ST_IDLE;
            end
            ST_ADDR: begin
                // collecting address byte
                if (bitcnt == 3'd7 && scl_rising) begin
                    // address byte complete (rx_shift now contains address+R/W)
                    // Check for address match 0x3C (7-bit); address bits are [7:1]
                    if (rx_shift[7:1] == 7'h3C) begin
                        addr_match = 1'b1;
                        dir        = rx_shift[0]; // 0 = write, 1 = read
                        next_state = ST_ACK_ADDR;
                    end else begin
                        addr_match = 1'b0;
                        next_state = ST_IGNORE;
                    end
                end
            end
            ST_ACK_ADDR: begin
                // After ACK bit we move depending on direction
                if (scl_rising) begin
                    if (!addr_match) begin
                        next_state = ST_IDLE;
                    end else if (dir == 1'b0) begin
                        // write direction – next byte is pointer
                        next_state = ST_WR_PTR;
                    end else begin
                        // read direction – prepare first transmit byte
                        tx_shift = read_data(pointer);
                        // increment pointer after loading transmit data
                        pointer = pointer + 8'd1;
                        next_state = ST_RD_DATA;
                    end
                end
            end
            ST_WR_PTR: begin
                // Receiving pointer byte
                if (bitcnt == 3'd7 && scl_rising) begin
                    pointer = rx_shift;
                    next_state = ST_ACK_WR_PTR;
                end
            end
            ST_ACK_WR_PTR: begin
                if (scl_rising) begin
                    // After ACK, expect data bytes
                    next_state = ST_WR_DATA;
                end
            end
            ST_WR_DATA: begin
                // Receive data byte to write
                if (bitcnt == 3'd7 && scl_rising) begin
                    // Data byte complete; write will be performed during ACK state
                    next_state = ST_ACK_WR_DATA;
                end
            end
            ST_ACK_WR_DATA: begin
                if (scl_rising) begin
                    // Increment pointer after storing (handled in register block)
                    pointer = pointer + 8'd1;
                    // Stay in write data state to accept further bytes
                    next_state = ST_WR_DATA;
                end
            end
            ST_RD_DATA: begin
                // Transmit bits; after 8 bits, go to ACK_RD_DATA
                if (bitcnt == 3'd7 && scl_rising) begin
                    next_state = ST_ACK_RD_DATA;
                end
            end
            ST_ACK_RD_DATA: begin
                if (scl_rising) begin
                    // Sample master's ACK (already captured in sequential block)
                    if (sda_f == 1'b0) begin
                        // Master ACKed → send next byte
                        tx_shift = read_data(pointer);
                        pointer  = pointer + 8'd1;
                        next_state = ST_RD_DATA;
                    end else begin
                        // NACK → wait for next START
                        next_state = ST_IDLE;
                    end
                end
            end
            ST_IGNORE: begin
                // Remain ignoring until next START (handled by start_cond in sequential block)
                next_state = ST_IGNORE;
            end
            default: next_state = ST_IDLE;
        endcase
    end

endmodule
