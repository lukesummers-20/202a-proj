/* verilator lint_off BLKANDNBLK */
module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);
    // ----------------------------------------------------------------------
    // Register definitions
    // ----------------------------------------------------------------------
    typedef struct packed {
        logic [7:0] low;
        logic [7:0] high;
    } prer_t;

    typedef struct packed {
        logic EN;   // bit7
        logic IEN;  // bit6
    } ctr_t;

    typedef struct packed {
        logic STA;   // bit7
        logic STO;   // bit6
        logic RD;    // bit5
        logic WR;    // bit4
        logic ACK;   // bit3   (read‑ack control)
        logic IACK;  // bit0   (interrupt acknowledge)
    } cr_t;

    typedef struct packed {
        logic RxACK; // bit7
        logic BUSY;  // bit6
        logic AL;    // bit5
        logic TIP;   // bit1
        logic IF;    // bit0
    } sr_t;

    prer_t   prer_reg;     // prescale register (reset 0xFFFF)
    ctr_t    ctr_reg;      // control register (reset 0x00)
    logic [7:0] txr_reg;   // transmit register
    logic [7:0] rxr_reg;   // receive register
    cr_t     cr_reg;       // command register (write‑only)
    sr_t     sr_reg;       // status register (read‑only)

    // ----------------------------------------------------------------------
    // Reset values
    // ----------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_reg.low   <= 8'hFF;
            prer_reg.high  <= 8'hFF;
            ctr_reg.EN     <= 1'b0;
            ctr_reg.IEN    <= 1'b0;
            txr_reg        <= 8'h00;
            rxr_reg        <= 8'h00;
            sr_reg.RxACK   <= 1'b0;
            sr_reg.BUSY    <= 1'b0;
            sr_reg.AL      <= 1'b0;
            sr_reg.TIP     <= 1'b0;
            sr_reg.IF      <= 1'b0;
            cr_reg         <= '0;
        end else begin
            // ------------------------------------------------------------------
            // Register write handling (bus interface)
            // ------------------------------------------------------------------
            if (cyc_i && stb_i && we_i && !ack_o) begin
                unique case (adr_i)
                    3'd0: prer_reg.low  <= dat_i;               // PRER low byte
                    3'd1: prer_reg.high <= dat_i;               // PRER high byte
                    3'd2: begin                               // CTR
                        ctr_reg.EN  <= dat_i[7];
                        ctr_reg.IEN <= dat_i[6];
                    end
                    3'd3: txr_reg <= dat_i;                    // TXR
                    3'd4: begin                               // CR (write only)
                        cr_reg <= cr_t'(dat_i);
                    end
                    default: ; // unused addresses
                endcase
            end

            // ------------------------------------------------------------------
            // Command register latch – start a new command when appropriate
            // ------------------------------------------------------------------
            if (cr_reg.WR || cr_reg.RD || cr_reg.STO) begin
                // only act when EN is set and no command currently in progress
                if (ctr_reg.EN && !sr_reg.TIP && !sr_reg.AL) begin
                    // TIP set for WR/RD commands (spec)
                    sr_reg.TIP <= (cr_reg.WR || cr_reg.RD);
                    // start the command FSM (see below)
                end
            end

            // ------------------------------------------------------------------
            // Interrupt acknowledge handling
            // ------------------------------------------------------------------
            if (cr_reg.IACK) begin
                sr_reg.IF  <= 1'b0;
            end
        end
    end

    // ----------------------------------------------------------------------
    // Bus read handling
    // ----------------------------------------------------------------------
    always_comb begin
        unique case (adr_i)
            3'd0: dat_o = prer_reg.low;
            3'd1: dat_o = prer_reg.high;
            3'd2: dat_o = {ctr_reg.EN, ctr_reg.IEN, 6'd0};
            3'd3: dat_o = rxr_reg;               // read RXR
            3'd4: dat_o = {sr_reg.RxACK, sr_reg.BUSY, sr_reg.AL,
                           2'd0, sr_reg.TIP, sr_reg.IF};
            default: dat_o = 8'h00;
        endcase
    end

    // ----------------------------------------------------------------------
    // Acknowledge generation (one‑cycle pulse)
    // ----------------------------------------------------------------------
    logic ack_pending;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_pending <= 1'b0;
        end else begin
            // generate ack on the first cycle we see a valid cycle
            if (cyc_i && stb_i && !ack_pending) begin
                ack_pending <= 1'b1;
            end else begin
                ack_pending <= 1'b0;
            end
        end
    end
    assign ack_o = ack_pending;

    // ----------------------------------------------------------------------
    // Interrupt output
    // ----------------------------------------------------------------------
    assign inta_o = sr_reg.IF && ctr_reg.IEN;

    // ----------------------------------------------------------------------
    // I2C clock generator (based on PRER)
    // ----------------------------------------------------------------------
    // Period = PRER + 1
    logic [15:0] period;
    always_comb period = {prer_reg.high, prer_reg.low} + 16'd1;

    // Half‑cycle counter (low or high phase)
    logic [15:0] half_cnt;
    logic        scl_phase;          // 0 = low, 1 = high
    logic        half_tick;          // asserted when a half‑cycle finishes

    always_ff @(posedge clk) begin
        if (rst) begin
            half_cnt   <= 16'd0;
            scl_phase  <= 1'b1; // idle high
            half_tick  <= 1'b0;
        end else begin
            if (half_cnt == 16'd0) begin
                // start next half‑cycle
                half_cnt  <= period - 1;
                scl_phase <= ~scl_phase;
                half_tick <= 1'b1;
            end else begin
                // during high phase we must wait for bus release (clock stretching)
                if (scl_phase && (scl_i == 1'b0)) begin
                    // stretch – hold counter
                    half_tick <= 1'b0;
                end else begin
                    half_cnt  <= half_cnt - 1;
                    half_tick <= 1'b0;
                end
            end
        end
    end

    // ----------------------------------------------------------------------
    // Open‑drain drive signals (0 = pull low, 1 = release)
    // ----------------------------------------------------------------------
    logic scl_drive_low;
    logic sda_drive_low;

    assign scl_o = scl_drive_low ? 1'b0 : 1'b1;
    assign sda_o = sda_drive_low ? 1'b0 : 1'b1;

    // ----------------------------------------------------------------------
    // Master state machine (command execution)
    // ----------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_REPSTART,
        S_TX_BYTE,
        S_TX_ACK,
        S_RX_BYTE,
        S_RX_ACK,
        S_STOP,
        S_FINISH
    } state_t;

    state_t state, nxt_state;
    logic [2:0] bit_cnt;   // 0..7 for byte bits
    logic       ack_bit;   // sampled acknowledge bit

    // --------------------------------------------------------------
    // State transition
    // --------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            bit_cnt  <= 3'd0;
            sr_reg.RxACK <= 1'b0;
            sr_reg.BUSY   <= 1'b0;
            sr_reg.AL    <= 1'b0;
            sr_reg.IF    <= 1'b0;
            sr_reg.TIP   <= 1'b0;
        end else begin
            state <= nxt_state;

            // count bits during byte transfer
            if (state == S_TX_BYTE || state == S_RX_BYTE) begin
                if (half_tick && scl_phase == 1'b0) begin // falling edge (low phase start)
                    if (bit_cnt != 3'd7)
                        bit_cnt <= bit_cnt + 1'b1;
                end
            end else if (state != S_TX_BYTE && state != S_RX_BYTE) begin
                bit_cnt <= 3'd0;
            end

            // capture acknowledge after transmitting a byte
            if (state == S_TX_ACK && half_tick && scl_phase == 1'b1) begin // rising edge
                sr_reg.RxACK <= ~sda_i; // 0 = ACK received
            end

            // store received byte
            if (state == S_RX_BYTE && half_tick && scl_phase == 1'b1) begin // rising edge
                rxr_reg[7-bit_cnt] <= sda_i;
            end

            // status flag handling
            if (state == S_FINISH) begin
                sr_reg.TIP <= 1'b0;
                sr_reg.IF  <= 1'b1;
                sr_reg.BUSY <= 1'b0;
            end

            // bus busy flag
            if (state == S_START || state == S_REPSTART) begin
                sr_reg.BUSY <= 1'b1;
            end
        end
    end

    // --------------------------------------------------------------
    // Next‑state logic (combinatorial)
    // --------------------------------------------------------------
    always_comb begin
        // default assignments
        nxt_state      = state;
        scl_drive_low  = 1'b0; // release by default
        sda_drive_low  = 1'b0; // release by default

        // drive continuous SCL according to generated phase (unless overridden)
        if (scl_phase == 1'b0) begin
            scl_drive_low = 1'b1; // pull low during low phase
        end else begin
            scl_drive_low = 1'b0; // release during high phase
        end

        // FSM behaviour
        case (state)
            S_IDLE: begin
                if (cr_reg.STA) begin
                    nxt_state = S_START;
                end else if (cr_reg.WR) begin
                    nxt_state = S_TX_BYTE;
                end else if (cr_reg.RD) begin
                    nxt_state = S_RX_BYTE;
                end else if (cr_reg.STO) begin
                    nxt_state = S_STOP;
                end else begin
                    nxt_state = S_IDLE;
                end
                // set BUSY appropriately
                if (cr_reg.STA || cr_reg.WR || cr_reg.RD || cr_reg.STO) begin
                    sr_reg.BUSY = 1'b1;
                end
            end
            // ------------------------------------------------------
            // START condition: SCL high, then SDA falls
            // ------------------------------------------------------
            S_START: begin
                // ensure SCL is high (release)
                scl_drive_low = 1'b0;
                // generate start: pull SDA low while SCL high
                sda_drive_low = 1'b1;
                if (half_tick && scl_phase == 1'b1) begin // after at least one high phase
                    nxt_state = (cr_reg.WR) ? S_TX_BYTE :
                                (cr_reg.RD) ? S_RX_BYTE :
                                (cr_reg.STO) ? S_STOP : S_FINISH;
                end
            end
            // ------------------------------------------------------
            // Transmit a byte (8 bits MSB first)
            // ------------------------------------------------------
            S_TX_BYTE: begin
                // During low phase, drive SDA with current bit
                if (scl_phase == 1'b0) begin
                    sda_drive_low = ~txr_reg[7-bit_cnt]; // 0 = pull low, 1 = release
                end else begin
                    sda_drive_low = 1'b0; // release during high
                end
                // after last bit, move to ACK capture
                if (bit_cnt == 3'd7 && half_tick && scl_phase == 1'b1) begin
                    nxt_state = S_TX_ACK;
                end
            end
            // ------------------------------------------------------
            // Capture ACK after a transmitted byte
            // ------------------------------------------------------
            S_TX_ACK: begin
                // release SDA (master sends a '1')
                sda_drive_low = 1'b0;
                // wait for rising edge to sample
                if (half_tick && scl_phase == 1'b1) begin
                    nxt_state = (cr_reg.STO) ? S_STOP : S_FINISH;
                end
            end
            // ------------------------------------------------------
            // Receive a byte (8 bits)
            // ------------------------------------------------------
            S_RX_BYTE: begin
                // Release SDA so slave can drive
                sda_drive_low = 1'b0;
                // sample bits on rising edge
                if (half_tick && scl_phase == 1'b1) begin
                    // sampling already done in sequential block
                    if (bit_cnt == 3'd7) begin
                        nxt_state = S_RX_ACK;
                    end
                end
            end
            // ------------------------------------------------------
            // Send ACK/NACK after a received byte
            // ------------------------------------------------------
            S_RX_ACK: begin
                // Generate ACK/NACK on the 9th clock
                if (scl_phase == 1'b0) begin
                    // drive SDA according to command ACK bit (0 = ACK, 1 = NACK)
                    sda_drive_low = cr_reg.ACK ? 1'b0 : 1'b1; // 0 = pull low (ACK), 1 = release (NACK)
                end else begin
                    sda_drive_low = 1'b0; // release during high
                end
                if (half_tick && scl_phase == 1'b1) begin
                    nxt_state = (cr_reg.STO) ? S_STOP : S_FINISH;
                end
            end
            // ------------------------------------------------------
            // STOP condition: SDA rises while SCL high
            // ------------------------------------------------------
            S_STOP: begin
                // Ensure SDA low while SCL high
                if (scl_phase == 1'b1) begin
                    sda_drive_low = 1'b1; // pull SDA low
                end else begin
                    sda_drive_low = 1'b0; // release during low
                end
                // After a high phase, release SDA to generate STOP
                if (half_tick && scl_phase == 1'b1) begin
                    sda_drive_low = 1'b0; // release SDA – STOP edge
                    nxt_state = S_FINISH;
                end
            end
            // ------------------------------------------------------
            // Finish – raise IF and clear TIP
            // ------------------------------------------------------
            S_FINISH: begin
                // All lines released
                scl_drive_low = 1'b0;
                sda_drive_low = 1'b0;
                nxt_state = S_IDLE;
            end
            default: begin
                nxt_state = S_IDLE;
            end
        endcase
    end

endmodule
