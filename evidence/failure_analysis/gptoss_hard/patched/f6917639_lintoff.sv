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
    // ------------------------------------------------------------
    // Register file
    // ------------------------------------------------------------
    logic [15:0] prer;            // prescale register
    logic [7:0]  ctr;             // control register
    logic [7:0]  txr;             // transmit register
    logic [7:0]  rxr;             // receive register
    logic        rxack;            // acknowledge from slave after write
    // ------------------------------------------------------------
    // Command latch
    // ------------------------------------------------------------
    logic        cmd_pending;
    logic [7:0]  cmd_latch;
    logic        cmd_sta, cmd_sto, cmd_wr, cmd_rd, cmd_ack;
    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_START,
        S_WR_BIT,
        S_WR_ACK,
        S_RD_BIT,
        S_RD_ACK,
        S_STOP,
        S_DONE
    } state_t;

    state_t      fsm_state, fsm_next;
    logic [2:0]  bit_cnt;          // counts bits 7..0
    // ------------------------------------------------------------
    // Timing generation
    // ------------------------------------------------------------
    logic [15:0] prescale_cnt;
    logic        scl_int;          // internal generated SCL (0 = low, 1 = high)
    logic        scl_int_prev;
    // ------------------------------------------------------------
    // Status flags
    // ------------------------------------------------------------
    logic        tip;              // transfer in progress flag
    logic        iflag;            // interrupt flag
    logic        al;               // arbitration lost flag
    logic        busy;             // bus busy flag
    // ------------------------------------------------------------
    // Bus interface helpers
    // ------------------------------------------------------------
    logic        ack_req;
    logic [7:0] read_data;
    // ------------------------------------------------------------
    // Previous line values for edge detection
    // ------------------------------------------------------------
    logic        sda_i_prev;
    // ------------------------------------------------------------
    // ----------------------------------------------------------------
    // Prescale counter and internal SCL generator (ignores stretch for
    // simplicity – synthesis‑friendly)
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= 16'd0;
            scl_int      <= 1'b1;          // released (high) after reset
        end else begin
            if (prescale_cnt == 0) begin
                prescale_cnt <= (prer + 1'b1) - 1'b1;
                scl_int      <= ~scl_int;
            end else begin
                prescale_cnt <= prescale_cnt - 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst)
            scl_int_prev <= 1'b1;
        else
            scl_int_prev <= scl_int;
    end

    // Edge detection on internal SCL
    logic scl_rising, scl_falling;
    assign scl_rising  =  scl_int && !scl_int_prev;
    assign scl_falling = !scl_int &&  scl_int_prev;

    // ----------------------------------------------------------------
    // Bus busy detection (observed start/stop on the real bus)
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            busy       <= 1'b0;
            sda_i_prev <= 1'b1;
        end else begin
            // start condition on bus
            if (scl_i && sda_i && !sda_i_prev) busy <= 1'b1;
            // stop condition on bus
            if (scl_i && !sda_i && sda_i_prev) busy <= 1'b0;
            sda_i_prev <= sda_i;
        end
    end

    // ----------------------------------------------------------------
    // Arbitration loss detection
    // ----------------------------------------------------------------
    logic arbitration_lost;
    always_ff @(posedge clk) begin
        if (rst) begin
            arbitration_lost <= 1'b0;
        end else begin
            // case 1: we released SDA (trying to send a '1') but another device pulls it low
            if (scl_i && (sda_o == 1'b1) && (sda_i == 1'b0))
                arbitration_lost <= 1'b1;
            // case 2: a STOP appears on the bus while we are not generating it
            else if (scl_i && !sda_i && sda_i_prev && (fsm_state != S_STOP))
                arbitration_lost <= 1'b1;
            else
                arbitration_lost <= 1'b0;
        end
    end

    // ----------------------------------------------------------------
    // Register file write handling (synchronous, one‑cycle effect)
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer          <= 16'hFFFF;
            ctr           <= 8'h00;
            txr           <= 8'h00;
            rxr           <= 8'h00;
            rxack         <= 1'b0;
            cmd_pending   <= 1'b0;
            cmd_latch     <= 8'h00;
            iflag         <= 1'b0;
            tip           <= 1'b0;
            al            <= 1'b0;
        end else begin
            // register write
            if (cyc_i && stb_i && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: ctr         <= dat_i & 8'hC0;               // only EN and IEN are writable
                    3'd3: txr         <= dat_i;
                    3'd4: begin
                        cmd_latch   <= dat_i;
                        // IACK handling
                        if (dat_i[0]) iflag <= 1'b0;
                        // command start detection
                        if (ctr[7] && (dat_i[4] || dat_i[5] || dat_i[6])) begin
                            cmd_pending <= 1'b1;
                        end
                    end
                    default: ; // unused addresses
                endcase
            end

            // command latch processing (once per command)
            if (cmd_pending && !tip) begin
                // decode command bits
                {cmd_sta, cmd_sto, cmd_wr, cmd_rd, cmd_ack} <=
                    {cmd_latch[7], cmd_latch[6], cmd_latch[4], cmd_latch[5], cmd_latch[3]};
                // TIP is set for any transfer (RD or WR)
                if (cmd_latch[4] || cmd_latch[5]) tip <= 1'b1;
                cmd_pending <= 1'b0;
            end

            // arbitration loss handling
            if (arbitration_lost) begin
                al   <= 1'b1;
                iflag<= 1'b1;
                tip  <= 1'b0;
                // release lines – forced by output logic (see below)
            end

            // completion of a command (signalled by FSM via DONE transition)
            // (handled inside FSM)

            // clear AL on a new START command
            if (cmd_sta) al <= 1'b0;
        end
    end

    // ----------------------------------------------------------------
    // FSM Next‑State Logic
    // ----------------------------------------------------------------
    always_comb begin
        // default assignments
        fsm_next = fsm_state;
        case (fsm_state)
            S_IDLE: begin
                if (cmd_pending) begin
                    // command already decoded in sequential block above,
                    // fsm will react based on cmd_sta, cmd_wr, cmd_rd, cmd_sto
                    if (cmd_sta)          fsm_next = S_START;
                    else if (cmd_wr)      fsm_next = S_WR_BIT;
                    else if (cmd_rd)      fsm_next = S_RD_BIT;
                    else if (cmd_sto)     fsm_next = S_STOP;
                    else                  fsm_next = S_DONE;
                end
            end
            // ---- START -------------------------------------------------
            S_START: begin
                // generate START while SCL is high (sda_o low)
                if (scl_falling) begin
                    // after the first low phase move to next phase
                    if (cmd_wr) begin
                        bit_cnt = 3'd7;
                        fsm_next = S_WR_BIT;
                    end else if (cmd_rd) begin
                        bit_cnt = 3'd7;
                        fsm_next = S_RD_BIT;
                    end else if (cmd_sto) begin
                        fsm_next = S_STOP;
                    end else begin
                        fsm_next = S_DONE;
                    end
                end
            end
            // ---- WRITE BYTE --------------------------------------------
            S_WR_BIT: begin
                // drive data during low phase
                // (sda_o assignment done later)
                if (scl_falling) begin
                    if (bit_cnt == 0) begin
                        fsm_next = S_WR_ACK;
                    end else begin
                        bit_cnt = bit_cnt - 1'b1;
                    end
                end
            end
            S_WR_ACK: begin
                // release SDA, sample ACK on rising edge
                if (scl_rising) begin
                    rxack = sda_i;           // 0 = ACK, 1 = NACK
                end
                if (scl_falling) begin
                    if (cmd_sto) fsm_next = S_STOP;
                    else begin
                        fsm_next = S_DONE;
                    end
                end
            end
            // ---- READ BYTE ---------------------------------------------
            S_RD_BIT: begin
                // release SDA (1) while clock low, sample data on rising edge
                if (scl_rising) begin
                    rxr = {rxr[6:0], sda_i};
                end
                if (scl_falling) begin
                    if (bit_cnt == 0) begin
                        fsm_next = S_RD_ACK;
                    end else begin
                        bit_cnt = bit_cnt - 1'b1;
                    end
                end
            end
            S_RD_ACK: begin
                // drive ACK/NACK during ninth pulse
                if (scl_falling) begin
                    if (cmd_sto) fsm_next = S_STOP;
                    else begin
                        fsm_next = S_DONE;
                    end
                end
            end
            // ---- STOP -------------------------------------------------
            S_STOP: begin
                // generate STOP: SDA rises while SCL is high
                if (scl_rising) begin
                    fsm_next = S_DONE;
                end
            end
            // ---- DONE -------------------------------------------------
            S_DONE: begin
                // flag updates (IF, TIP) handled in sequential block below
                fsm_next = S_IDLE;
            end
            default: fsm_next = S_IDLE;
        endcase
    end

    // ----------------------------------------------------------------
    // FSM Sequential update and side‑effects
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            fsm_state <= S_IDLE;
        end else begin
            // arbitration loss forces return to IDLE immediately
            if (arbitration_lost) begin
                fsm_state <= S_IDLE;
            end else begin
                fsm_state <= fsm_next;
            end

            // command‑completion side‑effects
            if (fsm_state == S_DONE) begin
                tip   <= 1'b0;
                iflag <= 1'b1;               // set interrupt flag
            end
        end
    end

    // ----------------------------------------------------------------
    // Output driver logic for open‑drain lines
    // ----------------------------------------------------------------
    always_comb begin
        // default – release both lines
        scl_o = 1'b1;
        sda_o = 1'b1;

        // enforce line release on arbitration loss or reset
        if (rst || arbitration_lost) begin
            scl_o = 1'b1;
            sda_o = 1'b1;
        end else begin
            // drive SCL low only when we want a low phase
            if (fsm_state != S_IDLE && !scl_int) begin
                scl_o = 1'b0;               // drive low
            end else begin
                scl_o = 1'b1;               // release
            end

            case (fsm_state)
                S_START: begin
                    // START condition while SCL is high: pull SDA low
                    if (scl_int) sda_o = 1'b0;
                    else        sda_o = 1'b0; // keep low during low phase
                end
                S_WR_BIT: begin
                    // drive data bit while clock is low
                    if (!scl_int) begin
                        sda_o = txr[bit_cnt];
                    end else begin
                        sda_o = txr[bit_cnt]; // hold value during high
                    end
                end
                S_WR_ACK: begin
                    // ninth pulse – release SDA (receive ACK)
                    sda_o = 1'b1;
                end
                S_RD_BIT: begin
                    // receive data – release SDA
                    sda_o = 1'b1;
                end
                S_RD_ACK: begin
                    // drive ACK/NACK depending on cmd_ack
                    if (!scl_int) begin
                        sda_o = cmd_ack ? 1'b1 : 1'b0;
                    end else begin
                        sda_o = cmd_ack ? 1'b1 : 1'b0;
                    end
                end
                S_STOP: begin
                    // generate STOP: ensure SDA low while SCL high, then release SDA
                    if (scl_int) begin
                        // during high phase, release SDA to generate rise
                        sda_o = 1'b1;
                    end else begin
                        // during low phase, keep SDA low
                        sda_o = 1'b0;
                    end
                end
                default: begin
                    // idle – both lines released
                    sda_o = 1'b1;
                end
            endcase
        end
    end

    // ----------------------------------------------------------------
    // Register‑bus read data and acknowledge generation
    // ----------------------------------------------------------------
    always_comb begin
        case (adr_i)
            3'd0: read_data = prer[7:0];
            3'd1: read_data = prer[15:8];
            3'd2: read_data = ctr;
            3'd3: read_data = rxr;
            3'd4: read_data = {rxack, busy, al, 3'b0, tip, iflag};
            default: read_data = 8'h00;
        endcase
    end

    // acknowledge pulse – one cycle per access
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_req <= 1'b0;
        end else begin
            if (cyc_i && stb_i && !ack_req) begin
                ack_req <= 1'b1;
            end else begin
                ack_req <= 1'b0;
            end
        end
    end
    assign ack_o = ack_req;

    // drive read data only during the acknowledge cycle
    assign dat_o = ack_req ? read_data : 8'h00;

    // ----------------------------------------------------------------
    // Interrupt output
    // ----------------------------------------------------------------
    assign inta_o = iflag && ctr[6];

endmodule
