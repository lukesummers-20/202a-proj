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
    // --------------------------------------------------------
    // Register definitions
    // --------------------------------------------------------
    logic [7:0] prer_lo;                 // PRER low byte
    logic [7:0] prer_hi;                 // PRER high byte
    logic [15:0] prer;    // combined prescale value
    logic [7:0] ctr;                     // Control register
    logic [7:0] txr;                     // Transmit register
    logic [7:0] rxr;                     // Receive register (latched after read)
    // Status register as a packed struct
    typedef struct packed {
        logic        RxACK;   // bit7
        logic        BUSY;   // bit6
        logic        AL;     // bit5
        logic [2:0]  rsvd;   // bits4:2 – always 0
        logic        TIP;    // bit1
        logic        IF;     // bit0
    } sr_t;
    sr_t sr;

    // --------------------------------------------------------
    // Command register capture (write‑only)
    // --------------------------------------------------------
    typedef struct packed {
        logic STA;
        logic STO;
        logic RD;
        logic WR;
        logic ACK;      // for read‑acknowledge
        logic IACK;     // clear interrupt flag
    } cr_t;
    cr_t cr_cmd;               // latched from CR write
    logic cr_new;              // pulses when a new command is captured

    // --------------------------------------------------------
    // Bus interface – acknowledge generation and data path
    // --------------------------------------------------------
    // Acknowledge is a single‑cycle pulse when a new transfer is seen
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= cyc_i && stb_i && !ack_o; // raise for one cycle
        end
    end

    // Write side of the register interface
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_lo   <= 8'hFF;
            prer_hi   <= 8'hFF;
            ctr       <= 8'h00;
            txr       <= 8'h00;
            cr_cmd    <= '0;
            cr_new    <= 1'b0;
        end else begin
            cr_new <= 1'b0;
            if (cyc_i && stb_i && we_i && ack_o) begin
                case (adr_i)
                    3'd0:  prer_lo <= dat_i;
                    3'd1:  prer_hi <= dat_i;
                    3'd2:  ctr     <= dat_i & 8'hC0;      // only EN and IEN are writable
                    3'd3:  txr     <= dat_i;
                    3'd4: begin
                        // capture command bits
                        cr_cmd.STA  <= dat_i[7];
                        cr_cmd.STO  <= dat_i[6];
                        cr_cmd.RD   <= dat_i[5];
                        cr_cmd.WR   <= dat_i[4];
                        cr_cmd.ACK  <= dat_i[3];
                        cr_cmd.IACK <= dat_i[0];
                        cr_new      <= 1'b1;
                    end
                    default: ; // unused addresses ignored
                endcase
            end
        end
    end

    // Read side of the register interface
    always_comb begin
        dat_o = 8'h00;
        if (ack_o) begin
            case (adr_i)
                3'd0: dat_o = prer_lo;
                3'd1: dat_o = prer_hi;
                3'd2: dat_o = ctr;
                3'd3: dat_o = rxr;          // read RXR
                3'd4: dat_o = {sr.RxACK, sr.BUSY, sr.AL, 3'b0, sr.TIP, sr.IF};
                default: dat_o = 8'h00;
            endcase
        end
    end

    // --------------------------------------------------------
    // Prescale handling (P = PRER+1)
    // --------------------------------------------------------
    always_comb prer = {prer_hi,prer_lo};

    // --------------------------------------------------------
    // Simple timer – counts down prescale cycles
    // --------------------------------------------------------
    logic [15:0] timer;
    logic        timer_en;

    always_ff @(posedge clk) begin
        if (rst) begin
            timer     <= 16'd0;
            timer_en  <= 1'b0;
        end else if (timer_en) begin
            if (timer != 16'd0) timer <= timer - 16'd1;
            else               timer_en <= 1'b0;
        end
    end

    // --------------------------------------------------------
    // Arbitration‑lost detection
    // --------------------------------------------------------
    logic arb_lost;
    // condition: we released SDA (sda_o = 1) but see SDA low while SCL high
    assign arb_lost = (scl_i && sda_o && !sda_i);

    // --------------------------------------------------------
    // State machine – I2C bus controller
    // --------------------------------------------------------
    typedef enum logic [3:0] {
        FSM_IDLE,
        FSM_START,          // generate START
        FSM_WR_BIT,         // write a data bit (low phase)
        FSM_WR_HIGH,       // high phase of a write bit
        FSM_WR_ACK,         // ninth clock pulse after a write byte
        FSM_RD_BIT,         // read a data bit (low phase)
        FSM_RD_HIGH,        // high phase – sample bit
        FSM_RD_ACK,         // ninth pulse after a read byte (master ACK/NACK)
        FSM_STOP,           // generate STOP
        FSM_DONE,           // command finished – set IF
        FSM_ARBIT_LOST,     // arbitration lost handling
        FSM_RELEASE         // release lines after arbitration loss
    } fsm_state_t;
    fsm_state_t fsm_state, fsm_next;

    // shift registers and counters
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;
    logic [2:0] bit_cnt;          // 0‑7

    // ----------------------------------------------------------------
    // Sequential state transition
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            fsm_state   <= FSM_IDLE;
            scl_o       <= 1'b1;
            sda_o       <= 1'b1;
            sr          <= '0;
            rxr         <= 8'h00;
            timer_en    <= 1'b0;
            arb_lost    <= 1'b0;
        end else begin
            // arbitration loss can pre‑empt any state
            if (arb_lost && sr.TIP) begin
                fsm_state <= FSM_ARBIT_LOST;
                sr.AL    <= 1'b1;
                sr.IF    <= 1'b1;
                sr.TIP   <= 1'b0;
                scl_o    <= 1'b1;
                sda_o    <= 1'b1;
                timer_en <= 1'b0;
            end else begin
                fsm_state <= fsm_next;
            end
        end
    end

    // ----------------------------------------------------------------
    // Combinational next‑state logic and outputs
    // ----------------------------------------------------------------
    always_comb begin
        // defaults
        fsm_next   = fsm_state;
        timer_en   = 1'b0;               // assume timer stays disabled unless explicitly started
        // keep defaults for lines
        // (lines are only driven in explicit states)
        case (fsm_state)
            FSM_IDLE: begin
                scl_o = 1'b1;
                sda_o = 1'b1;
                // clear TIP when idle
                sr.TIP = 1'b0;
                // look for a new command
                if (cr_new && ctr[7]) begin // EN must be set
                    // any command that has STA, WR, RD or STO starts a transaction
                    if (cr_cmd.STA) begin
                        fsm_next = FSM_START;
                        sr.TIP   = 1'b1;
                        sr.AL    = 1'b0;            // STA clears arbitration‑lost flag
                    end else if (cr_cmd.WR) begin
                        tx_shift = txr;
                        bit_cnt  = 3'd7;
                        fsm_next = FSM_WR_BIT;
                        sr.TIP   = 1'b1;
                    end else if (cr_cmd.RD) begin
                        bit_cnt  = 3'd7;
                        fsm_next = FSM_RD_BIT;
                        sr.TIP   = 1'b1;
                    end else if (cr_cmd.STO) begin
                        fsm_next = FSM_STOP;
                        sr.TIP   = 1'b1;
                    end else begin
                        // command without action – just set IF
                        fsm_next = FSM_DONE;
                    end
                end
                // clear interrupt flag if IACK was written
                if (cr_new && cr_cmd.IACK) sr.IF = 1'b0;
            end

            // ----------------------------------------------------
            // START condition: both lines high, then SDA falls while SCL high
            // ----------------------------------------------------
            FSM_START: begin
                // ensure both lines released
                scl_o = 1'b1;
                sda_o = 1'b1;
                // start timer for the required low‑time (P cycles)
                if (!timer_en) begin
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    // Create the falling edge on SDA while SCL stays high
                    sda_o = 1'b0;
                    // wait another P cycles before moving on
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                    fsm_next = FSM_WR_BIT; // next step after start will be whatever command follows
                end
            end

            // ----------------------------------------------------
            // Write a data bit (low phase)
            // ----------------------------------------------------
            FSM_WR_BIT: begin
                // drive SCL low and set SDA to current data bit
                scl_o = 1'b0;
                sda_o = tx_shift[bit_cnt];
                if (!timer_en) begin
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    fsm_next = FSM_WR_HIGH; // go to high phase
                end
            end

            // ----------------------------------------------------
            // Write a data bit (high phase)
            // ----------------------------------------------------
            FSM_WR_HIGH: begin
                // release SCL (let it go high)
                scl_o = 1'b1;
                sda_o = tx_shift[bit_cnt]; // keep data stable
                if (!timer_en) begin
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    if (bit_cnt == 3'd0) begin
                        fsm_next = FSM_WR_ACK; // after last data bit
                    end else begin
                        bit_cnt  = bit_cnt - 3'd1;
                        fsm_next = FSM_WR_BIT; // next bit
                    end
                end
            end

            // ----------------------------------------------------
            // Ninth pulse – receive ACK from slave after a write byte
            // ----------------------------------------------------
            FSM_WR_ACK: begin
                // release SDA (master does not drive it during ACK)
                sda_o = 1'b1;
                // generate low then high pulse on SCL
                if (!timer_en) begin
                    scl_o    = 1'b0;
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    scl_o    = 1'b1;               // now high, sample slave ACK
                    // capture ACK level (0 = ACK, 1 = NACK)
                    sr.RxACK = sda_i;
                    fsm_next = FSM_DONE;
                end
            end

            // ----------------------------------------------------
            // Read a data bit – master releases SDA, slave drives it
            // ----------------------------------------------------
            FSM_RD_BIT: begin
                // drive SCL low, release SDA
                scl_o = 1'b0;
                sda_o = 1'b1;               // release
                if (!timer_en) begin
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    fsm_next = FSM_RD_HIGH;
                end
            end

            // ----------------------------------------------------
            // Read a data bit – high phase, sample SDA
            // ----------------------------------------------------
            FSM_RD_HIGH: begin
                // release SCL to go high
                scl_o = 1'b1;
                // keep SDA released
                sda_o = 1'b1;
                if (!timer_en) begin
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    // sample bit
                    rx_shift[bit_cnt] = sda_i;
                    if (bit_cnt == 3'd0) begin
                        rxr = rx_shift;    // latch received byte
                        fsm_next = FSM_RD_ACK;
                    end else begin
                        bit_cnt  = bit_cnt - 3'd1;
                        fsm_next = FSM_RD_BIT; // next bit
                    end
                end
            end

            // ----------------------------------------------------
            // Send ACK/NACK after a read byte (ninth pulse)
            // ----------------------------------------------------
            FSM_RD_ACK: begin
                // drive SDA according to ACK bit requested by host
                // ACK = 0 => pull low, NACK = 1 => release
                sda_o = cr_cmd.ACK ? 1'b1 : 1'b0;
                // generate low then high pulse on SCL
                if (!timer_en) begin
                    scl_o    = 1'b0;
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    scl_o    = 1'b1;
                    fsm_next = FSM_DONE;
                end
            end

            // ----------------------------------------------------
            // STOP condition generation
            // ----------------------------------------------------
            FSM_STOP: begin
                // Ensure SCL high, SDA low before the rising edge of SDA
                scl_o = 1'b1;
                sda_o = 1'b0;
                if (!timer_en) begin
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                end else if (timer == 16'd0) begin
                    // Release SDA while SCL stays high => STOP
                    sda_o = 1'b1;
                    // wait one more period to satisfy timing
                    timer    = prer + 16'd1;
                    timer_en = 1'b1;
                    fsm_next = FSM_DONE;
                end
            end

            // ----------------------------------------------------
            // Command completed – set status flags
            // ----------------------------------------------------
            FSM_DONE: begin
                sr.IF  = 1'b1;        // interrupt flag
                sr.TIP = 1'b0;
                // BUSY cleared on STOP
                if (cr_cmd.STO) sr.BUSY = 1'b0;
                // stay here one cycle then return to idle
                fsm_next = FSM_IDLE;
            end

            // ----------------------------------------------------
            // Arbitration lost handling – release bus quickly
            // ----------------------------------------------------
            FSM_ARBIT_LOST: begin
                // release both lines (already released in sequential part)
                scl_o = 1'b1;
                sda_o = 1'b1;
                // stay for up to 4 cycles then go idle
                fsm_next = FSM_RELEASE;
            end

            FSM_RELEASE: begin
                // simply move back to idle – lines are already released
                fsm_next = FSM_IDLE;
            end

            default: begin
                fsm_next = FSM_IDLE;
            end
        endcase
    end

    // --------------------------------------------------------
    // Interrupt output – combinational based on IF and IEN
    // --------------------------------------------------------
    assign inta_o = sr.IF && ctr[6];

    // --------------------------------------------------------
    // End of module
    // --------------------------------------------------------
endmodule
