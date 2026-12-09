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
    //======================================================================
    //  Register definitions
    //======================================================================
    // prescale (16‑bit)
    logic [15:0] prer;
    // control register
    logic [7:0] ctr;          // bit0 EN, bit1 IEN
    // transmit register (TXR)
    logic [7:0] txr;
    // receive register (RXR)
    logic [7:0] rxr;
    // command register (write only)
    logic [7:0] cr;
    // status register (read only)
    logic        sr_if;   // bit7
    logic        sr_tip;  // bit6
    logic        sr_al;   // bit2
    logic        sr_busy; // bit1
    logic        sr_rxack;// bit0

    //======================================================================
    //  Wishbone‑like bus interface (single‑cycle ack)
    //======================================================================
    logic bus_ack;
    always_ff @(posedge clk) begin
        if (rst) begin
            bus_ack <= 1'b0;
        end else begin
            bus_ack <= (cyc_i && stb_i) ? 1'b1 : 1'b0;
        end
    end

    // read data
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = rxr;
            3'd4:   dat_o = {sr_if, sr_tip, 3'b0, sr_al, sr_busy, sr_rxack};
            default:dat_o = 8'h00;
        endcase
    end

    // write datapath
    always_ff @(posedge clk) begin
        if (rst) begin
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            cr     <= 8'h00;
        end else begin
            if (cyc_i && stb_i && we_i) begin
                unique case (adr_i)
                    3'd0:   prer[7:0]   <= dat_i;
                    3'd1:   prer[15:8]  <= dat_i;
                    3'd2:   ctr         <= dat_i;
                    3'd3:   txr         <= dat_i;
                    3'd4:   cr          <= dat_i; // command register
                    default: ;
                endcase
            end
        end
    end

    assign ack_o = bus_ack;

    //======================================================================
    //  Internal constants and types
    //======================================================================
    localparam PRESCALE_MAX = 16'hFFFF;

    typedef enum logic [3:0] {
        FSM_IDLE,
        FSM_START,
        FSM_TX_BYTE,
        FSM_TX_ACK,
        FSM_RX_BYTE,
        FSM_RX_ACK,
        FSM_STOP,
        FSM_WAIT
    } fsm_t;

    //======================================================================
    //  Core control & status handling
    //======================================================================
    // enable flag
    logic en;
    assign en = ctr[0];

    // command fields (decoded from CR)
    logic cmd_sta, cmd_sto, cmd_wr, cmd_rd, cmd_ack, cmd_iack;
    assign cmd_iack = cr[0];
    assign cmd_ack  = cr[3];
    assign cmd_wr   = cr[4];
    assign cmd_rd   = cr[5];
    assign cmd_sto  = cr[6];
    assign cmd_sta  = cr[7];

    // clear interrupt flag with IACK
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_if <= 1'b0;
        end else if (cmd_iack) begin
            sr_if <= 1'b0;
        end else if (sr_if && !sr_al && !sr_tip) begin
            // IF stays set until cleared by IACK
            sr_if <= sr_if;
        end
    end

    // interrupt output (may be delayed up to 2 clk cycles)
    always_ff @(posedge clk) begin
        if (rst) inta_o <= 1'b0;
        else     inta_o <= (sr_if && ctr[1]) ? 1'b1 : 1'b0;
    end

    //======================================================================
    //  Clock generator (open‑drain SCL)
    //======================================================================
    logic [15:0] clk_cnt;
    logic        scl_phase;      // 0 = low, 1 = high
    logic        scl_o_int;     // internal drive value

    // prescale value P = prer+1 (minimum 3 per spec)
    logic [15:0] prescale;
    assign prescale = (prer < 16'd2) ? 16'd2 : prer; // guarantee ≥2 -> P≥3

    // counter and phase handling; respect clock stretching
    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt   <= 16'd0;
            scl_phase <= 1'b1;      // idle high
            scl_o_int <= 1'b1;
        end else begin
            // decrement only when counting is permitted
            if (clk_cnt == 16'd0) begin
                // toggle phase
                scl_phase <= ~scl_phase;
                clk_cnt   <= prescale;
            end else begin
                // stretching: if we are in high phase and line is held low, pause
                if (scl_phase && (scl_i == 1'b0)) begin
                    // hold counter
                    clk_cnt <= clk_cnt;
                end else begin
                    clk_cnt <= clk_cnt - 16'd1;
                end
            end

            // drive low during low phase, release during high phase
            scl_o_int <= (scl_phase) ? 1'b1 : 1'b0;
        end
    end

    assign scl_o = (en) ? scl_o_int : 1'b1; // when disabled, release line

    //======================================================================
    //  Edge detection for SCL and SDA
    //======================================================================
    logic scl_i_q, scl_i_qq;
    logic sda_i_q, sda_i_qq;
    always_ff @(posedge clk) begin
        scl_i_q  <= scl_i;
        scl_i_qq <= scl_i_q;
        sda_i_q  <= sda_i;
        sda_i_qq <= sda_i_q;
    end
    wire scl_rising = (scl_i_q  && !scl_i_qq);
    wire scl_falling= (!scl_i_q &&  scl_i_qq);
    wire sda_rising = (sda_i_q && !sda_i_qq);
    wire sda_falling = (!sda_i_q && sda_i_qq);

    //======================================================================
    //  Main FSM – command execution
    //======================================================================
    fsm_t  fsm;
    logic [2:0] bit_cnt;       // counts 0‑7
    logic [7:0] shift_reg;
    logic       ack_sampled;   // sampled ACK/NACK from slave
    logic       arbitration_lost;

    // default driving values
    logic sda_o_int;
    assign sda_o = (en) ? sda_o_int : 1'b1; // release when disabled

    // synchronous state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            fsm           <= FSM_IDLE;
            sda_o_int     <= 1'b1;
            sr_tip        <= 1'b0;
            sr_busy       <= 1'b0;
            sr_al         <= 1'b0;
            sr_rxack      <= 1'b0;
            rxr           <= 8'h00;
            bit_cnt       <= 3'd0;
            shift_reg     <= 8'h00;
            ack_sampled   <= 1'b0;
            arbitration_lost <= 1'b0;
        end else begin
            // --------------------------------------------------------------
            // Arbitration loss detection (shared for all states)
            // --------------------------------------------------------------
            // Lost when we release SDA (sda_o_int == 1) but SDA is driven low
            // while SCL is high.
            if (sda_o_int && (sda_i == 1'b0) && scl_i) begin
                arbitration_lost <= 1'b1;
            end

            // Detect an unexpected STOP condition generated by another master
            if (sda_falling && scl_i) begin
                arbitration_lost <= 1'b1;
            end

            // --------------------------------------------------------------
            // FSM transitions
            // --------------------------------------------------------------
            case (fsm)
                FSM_IDLE: begin
                    sda_o_int <= 1'b1; // release data line
                    if (en && (cr != 8'h00) && !sr_tip && !arbitration_lost) begin
                        // latch command
                        sr_tip    <= 1'b1;
                        sr_busy   <= 1'b1;
                        bit_cnt   <= 3'd7;
                        shift_reg <= txr;
                        // start condition handling
                        if (cmd_sta) begin
                            fsm <= FSM_START;
                        end else if (cmd_wr) begin
                            fsm <= FSM_TX_BYTE;
                        end else if (cmd_rd) begin
                            fsm <= FSM_RX_BYTE;
                        end else if (cmd_sto) begin
                            fsm <= FSM_STOP;
                        end else begin
                            fsm <= FSM_WAIT; // nothing to do
                        end
                        // clear command register after latching
                        cr <= 8'h00;
                    end
                end

                // ----------------------------------------------------------------
                // START condition
                // ----------------------------------------------------------------
                FSM_START: begin
                    // START: while SCL high, pull SDA low
                    if (scl_i && scl_rising) begin
                        sda_o_int <= 1'b0; // pull low
                    end
                    // After falling edge of SCL we are ready to send first bit
                    if (scl_falling) begin
                        // release SDA now (will be driven by TX byte)
                        sda_o_int <= (cmd_wr) ? shift_reg[7] : 1'b1;
                        fsm <= (cmd_wr) ? FSM_TX_BYTE : FSM_RX_BYTE;
                    end
                end

                // ----------------------------------------------------------------
                // TRANSMIT BYTE (WR)
                // ----------------------------------------------------------------
                FSM_TX_BYTE: begin
                    if (scl_rising) begin
                        // Data bit must be stable before rising edge, already set
                        // No action on rising edge
                    end
                    if (scl_falling) begin
                        if (bit_cnt == 3'd0) begin
                            // All 8 bits sent – now release SDA for ACK bit
                            sda_o_int <= 1'b1;  // release
                            fsm <= FSM_TX_ACK;
                        end else begin
                            // shift to next bit
                            bit_cnt   <= bit_cnt - 3'd1;
                            shift_reg <= {shift_reg[6:0], 1'b0};
                            // set SDA for next bit while SCL low
                            sda_o_int <= shift_reg[6];
                        end
                    end
                end

                // ----------------------------------------------------------------
                // RECEIVE ACK after a transmitted byte
                // ----------------------------------------------------------------
                FSM_TX_ACK: begin
                    // Sample slave ACK on the rising edge of SCL
                    if (scl_rising) begin
                        ack_sampled <= ~sda_i; // ACK = 0 (slave pulls low)
                        sr_rxack   <= ~sda_i;
                    end
                    // After ACK bit, possibly generate STOP or continue
                    if (scl_falling) begin
                        if (cmd_sto) begin
                            fsm <= FSM_STOP;
                        end else begin
                            // stay busy, wait for next command
                            fsm <= FSM_WAIT;
                        end
                    end
                end

                // ----------------------------------------------------------------
                // RECEIVE BYTE (RD)
                // ----------------------------------------------------------------
                FSM_RX_BYTE: begin
                    if (scl_rising) begin
                        // Sample data bit from slave
                        shift_reg[bit_cnt] <= sda_i;
                    end
                    if (scl_falling) begin
                        if (bit_cnt == 3'd0) begin
                            // All 8 bits received – now drive ACK/NACK
                            sda_o_int <= cmd_ack ? 1'b1 : 1'b0; // 1 = NACK (release), 0 = ACK (pull low)
                            fsm <= FSM_RX_ACK;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end

                // ----------------------------------------------------------------
                // SEND ACK/NACK after a received byte
                // ----------------------------------------------------------------
                FSM_RX_ACK: begin
                    // ACK/NACK bit is driven during the ninth clock pulse
                    // Sample completion on falling edge
                    if (scl_falling) begin
                        // Store received byte
                        rxr <= shift_reg;
                        // Release SDA after ACK/NACK bit
                        sda_o_int <= 1'b1;
                        // Generate STOP if requested
                        if (cmd_sto) begin
                            fsm <= FSM_STOP;
                        end else begin
                            fsm <= FSM_WAIT;
                        end
                    end
                end

                // ----------------------------------------------------------------
                // STOP condition
                // ----------------------------------------------------------------
                FSM_STOP: begin
                    // STOP: while SCL high, release SDA (already released) then
                    // ensure SDA goes high after SCL high.
                    if (scl_i && scl_rising) begin
                        sda_o_int <= 1'b1; // ensure released
                    end
                    if (scl_falling) begin
                        // after low phase, go idle
                        fsm <= FSM_WAIT;
                    end
                end

                // ----------------------------------------------------------------
                // WAIT – command complete, set status flags
                // ----------------------------------------------------------------
                FSM_WAIT: begin
                    // command finished
                    sr_tip   <= 1'b0;
                    sr_if    <= 1'b1;
                    if (!cmd_sto) begin
                        // bus remains busy if no STOP
                        sr_busy  <= 1'b1;
                    end else begin
                        sr_busy  <= 1'b0;
                    end
                    // return to idle, unless arbitration lost
                    if (arbitration_lost) begin
                        // arbitration lost handling
                        sr_al   <= 1'b1;
                        sr_if   <= 1'b1;
                        sr_tip  <= 1'b0;
                        sr_busy <= 1'b0;
                        fsm     <= FSM_IDLE;
                    end else begin
                        fsm     <= FSM_IDLE;
                    end
                end

                default: fsm <= FSM_IDLE;
            endcase

            // --------------------------------------------------------------------
            // Arbitration‑lost handling – takes precedence
            // --------------------------------------------------------------------
            if (arbitration_lost) begin
                // Immediately release both lines and reset core state
                sda_o_int <= 1'b1;
                // Status updates
                sr_al   <= 1'b1;
                sr_if   <= 1'b1;
                sr_tip  <= 1'b0;
                sr_busy <= 1'b0;
                // Return to idle
                fsm     <= FSM_IDLE;
                // clear pending command
                cr      <= 8'h00;
                // latch that arbitration loss only once per occurrence
                arbitration_lost <= 1'b0;
            end
        end
    end

    //======================================================================
    //  Reset handling (synchronous, active high)
    //======================================================================
    // All registers already reset above; ensure open‑drain lines released
    // after reset.
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_o         <= 1'b0;
            sda_o         <= 1'b0;
            sr_if         <= 1'b0;
            sr_tip        <= 1'b0;
            sr_al         <= 1'b0;
            sr_busy       <= 1'b0;
            sr_rxack      <= 1'b0;
            inta_o        <= 1'b0;
        end
    end

endmodule
