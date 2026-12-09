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
    // --------------------------------------------------------------------
    // Register file
    // --------------------------------------------------------------------
    logic [15:0] prer;               // prescale register (PRER)
    logic [7:0]  ctr;                // control register (CTR)
    logic [7:0]  txr;                // transmit register (TXR)
    logic [7:0]  rxr;                // receive register (RXR)

    // --------------------------------------------------------------------
    // Status bits
    // --------------------------------------------------------------------
    logic        tip;                 // transfer in progress
    logic        iflag;               // interrupt flag
    logic        al;                  // arbitration lost
    logic        busy;                // bus busy
    logic        rxack;               // ACK received from slave (0 = ACK)

    // --------------------------------------------------------------------
    // Command handling
    // --------------------------------------------------------------------
    typedef struct packed {
        logic       sta;            // start condition
        logic       sto;            // stop condition
        logic       rd;             // read
        logic       wr;             // write
        logic       ack;            // ACK after read
        logic       iack;           // clear IF
    } cr_t;

    cr_t         cr;                // latched command register
    logic        cr_write;          // pulse when a command is written

    // --------------------------------------------------------------------
    // Timing
    // --------------------------------------------------------------------
    logic [15:0] p_cnt;              // prescale value = PRER+1
    logic [15:0] timer;              // generic down‑counter
    logic        timer_active;

    // --------------------------------------------------------------------
    // I2C state machine
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        SM_IDLE,
        SM_RESTART_REL,
        SM_START_SETUP,
        SM_START_LOW,
        SM_BIT_LOW,
        SM_BIT_HIGH,
        SM_ACK_LOW,
        SM_ACK_HIGH,
        SM_STOP_SETUP,
        SM_STOP_LOW,
        SM_STOP_HIGH,
        SM_DONE,
        SM_ARB_LOST
    } sm_t;

    sm_t         sm, sm_next;
    logic [2:0]  bit_cnt;            // 0‑7 (MSB first)
    logic [7:0]  shift_reg;         // for TX/RX
    logic        sda_dir;           // 1 = drive low (0), 0 = release (1)
    logic [7:0]  cr_bits;            // latch of CR bits during command start
    logic        start_condition_req; // request to generate a start
    logic        stop_condition_req;  // request to generate a stop

    // --------------------------------------------------------------------
    // Register access handling (single‑cycle ACK)
    // --------------------------------------------------------------------
    logic        ack_q;
    logic [7:0]  read_data_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o        <= 1'b0;
            dat_o        <= 8'h00;
            ack_q        <= 1'b0;
            read_data_q  <= 8'h00;
            prer         <= 16'hFFFF;
            ctr          <= 8'h00;
            txr          <= 8'h00;
            rxr          <= 8'h00;
            tip          <= 1'b0;
            iflag        <= 1'b0;
            al           <= 1'b0;
            busy         <= 1'b0;
            rxack        <= 1'b0;
            cr_write     <= 1'b0;
            cr_bits      <= 8'h00;
        end else begin
            // ------------------------------------------------------------
            // Acknowledge generation (ack_o is high for exactly one cycle)
            // ------------------------------------------------------------
            if (cyc_i && stb_i && !ack_q) begin
                ack_o       <= 1'b1;
                ack_q       <= 1'b1;
                // write access
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]          <= dat_i;
                        3'd1: prer[15:8]         <= dat_i;
                        3'd2: ctr                <= dat_i & 8'hC0; // EN and IEN only
                        3'd3: txr                <= dat_i;
                        3'd4: begin
                                cr_bits          <= dat_i;
                                cr_write         <= 1'b1; // command write pulse
                                // IACK handling
                                if (dat_i[0]) iflag <= 1'b0;
                              end
                        default: ;
                    endcase
                end else begin
                    // read access
                    case (adr_i)
                        3'd0: read_data_q <= prer[7:0];
                        3'd1: read_data_q <= prer[15:8];
                        3'd2: read_data_q <= ctr;
                        3'd3: read_data_q <= rxr;
                        3'd4: read_data_q <= {iflag, tip, 3'h0, al, busy, rxack};
                        default: read_data_q <= 8'h00;
                    endcase
                    dat_o <= read_data_q;
                end
            end else begin
                ack_o <= 1'b0;
                ack_q <= 1'b0;
                cr_write <= 1'b0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Prescale value (P = PRER + 1)
    // --------------------------------------------------------------------
    always_comb p_cnt = prer + 16'd1;

    // --------------------------------------------------------------------
    // Command start detection
    // --------------------------------------------------------------------
    // A command is started when a write to CR contains any of STA/WR/RD/STO
    // bits and the core is enabled (CTR[7] = EN).
    logic cmd_start;
    always_comb begin
        cmd_start = cr_write && ctr[7] && (|cr_bits[7:4]);
    end

    // --------------------------------------------------------------------
    // FSM – combinational next‑state logic
    // --------------------------------------------------------------------
    always_comb begin
        // Default values
        sm_next          = sm;
        timer_active     = 1'b0;
        start_condition_req = 1'b0;
        stop_condition_req  = 1'b0;

        case (sm)
            SM_IDLE: begin
                if (cmd_start) begin
                    // latch command
                    cr.sta  = cr_bits[7];
                    cr.sto  = cr_bits[6];
                    cr.rd   = cr_bits[5];
                    cr.wr   = cr_bits[4];
                    cr.ack  = cr_bits[3];
                    cr.iack = cr_bits[0];

                    tip = 1'b1;                     // command in progress
                    // Decide whether we need a repeated start
                    if (busy && cr.sta) begin
                        // repeated start – first release both lines
                        sm_next      = SM_RESTART_REL;
                        timer_active = 1'b1;
                        timer        = p_cnt;
                    end else begin
                        // normal start – ensure both lines high first
                        sm_next      = SM_START_SETUP;
                        timer_active = 1'b1;
                        timer        = p_cnt;
                    end
                end
            end

            // ----------------------------------------------------------------
            // Repeated start – release both lines for at least P cycles,
            // then generate a start condition.
            // ----------------------------------------------------------------
            SM_RESTART_REL: begin
                if (!timer_active) begin
                    // after P cycles, pull SDA low while SCL stays high => START
                    start_condition_req = 1'b1;
                    sm_next = SM_START_LOW;
                end else begin
                    timer_active = 1'b1;
                end
            end

            // ----------------------------------------------------------------
            // Normal start – both lines high for P cycles, then falling SDA
            // ----------------------------------------------------------------
            SM_START_SETUP: begin
                if (!timer_active) begin
                    start_condition_req = 1'b1;
                    sm_next = SM_START_LOW;
                end else begin
                    timer_active = 1'b1;
                end
            end

            SM_START_LOW: begin
                // after generating START, drive SCL low to start first clock
                if (!timer_active) begin
                    timer_active = 1'b1;
                    timer        = p_cnt;
                    // prepare shift register
                    if (cr.wr) begin
                        shift_reg = txr;
                    end else begin
                        shift_reg = 8'h00;
                    end
                    bit_cnt    = 3'd7;
                    sm_next    = SM_BIT_LOW;
                end else begin
                    timer_active = 1'b1;
                end
            end

            // ----------------------------------------------------------------
            // Bit transmission – low phase
            // ----------------------------------------------------------------
            SM_BIT_LOW: begin
                if (!timer_active) begin
                    // drive SDA according to current bit (only for write)
                    if (cr.wr) begin
                        sda_dir = shift_reg[bit_cnt]; // 0 = drive low, 1 = release
                    end else begin
                        sda_dir = 1'b1; // release line for read
                    end
                    // now release SCL (high phase)
                    timer_active = 1'b1;
                    timer        = p_cnt;
                    sm_next      = SM_BIT_HIGH;
                end else begin
                    timer_active = 1'b1;
                end
            end

            // ----------------------------------------------------------------
            // Bit transmission – high phase (sample for read)
            // ----------------------------------------------------------------
            SM_BIT_HIGH: begin
                if (!timer_active) begin
                    // sample SDA for reads
                    if (cr.rd) begin
                        shift_reg[bit_cnt] = sda_i;
                    end
                    // prepare for next bit or ACK phase
                    if (bit_cnt == 0) begin
                        // all 8 bits transferred, now 9th clock for ACK/NACK
                        if (cr.wr) begin
                            sda_dir = 1'b1; // release SDA for slave ACK
                        end else if (cr.rd) begin
                            // send ACK/NACK according to CR[3]
                            sda_dir = cr.ack ? 1'b1 : 1'b0; // 0 = pull low (ACK), 1 = release (NACK)
                        end
                        timer_active = 1'b1;
                        timer        = p_cnt;
                        sm_next      = SM_ACK_LOW;
                    end else begin
                        bit_cnt = bit_cnt - 1;
                        // set SDA for next bit (write) now that SCL will go low again
                        if (cr.wr) begin
                            sda_dir = shift_reg[bit_cnt-1];
                        end else begin
                            sda_dir = 1'b1; // release
                        end
                        timer_active = 1'b1;
                        timer        = p_cnt;
                        sm_next      = SM_BIT_LOW;
                    end
                end else begin
                    timer_active = 1'b1;
                end
            end

            // ----------------------------------------------------------------
            // 9th clock – ACK/NACK handling
            // ----------------------------------------------------------------
            SM_ACK_LOW: begin
                if (!timer_active) begin
                    timer_active = 1'b1;
                    timer        = p_cnt;
                    sm_next      = SM_ACK_HIGH;
                end else begin
                    timer_active = 1'b1;
                end
            end

            SM_ACK_HIGH: begin
                if (!timer_active) begin
                    // For write: capture slave ACK level
                    if (cr.wr) begin
                        rxack = sda_i; // 0 = ACK, 1 = NACK
                    end
                    // Determine whether we need a STOP
                    if (cr.sto) begin
                        stop_condition_req = 1'b1;
                        sm_next = SM_STOP_SETUP;
                    end else begin
                        sm_next = SM_DONE;
                    end
                end else begin
                    timer_active = 1'b1;
                end
            end

            // ----------------------------------------------------------------
            // STOP generation (three phases)
            // ----------------------------------------------------------------
            SM_STOP_SETUP: begin
                // Ensure SDA low while SCL low for at least P cycles
                if (!timer_active) begin
                    timer_active = 1'b1;
                    timer        = p_cnt;
                    sda_dir      = 1'b0; // pull SDA low
                    sm_next      = SM_STOP_LOW;
                end else begin
                    timer_active = 1'b1;
                end
            end

            SM_STOP_LOW: begin
                if (!timer_active) begin
                    // Raise SCL (release) – still keep SDA low
                    timer_active = 1'b1;
                    timer        = p_cnt;
                    sda_dir      = 1'b0; // keep SDA low
                    sm_next      = SM_STOP_HIGH;
                end else begin
                    timer_active = 1'b1;
                end
            end

            SM_STOP_HIGH: begin
                if (!timer_active) begin
                    // Release SDA – rising edge while SCL is high => STOP
                    sda_dir = 1'b1; // release
                    sm_next = SM_DONE;
                end else begin
                    timer_active = 1'b1;
                end
            end

            SM_DONE: begin
                // Command completed
                tip   = 1'b0;
                iflag = 1'b1;
                if (cr.sto) busy = 1'b0;
                if (cr.rd) rxr = shift_reg;
                sm_next = SM_IDLE;
            end

            // ----------------------------------------------------------------
            // Arbitration lost handling – release both lines within 4 cycles
            // ----------------------------------------------------------------
            SM_ARB_LOST: begin
                if (!timer_active) begin
                    sm_next = SM_IDLE;
                end else begin
                    timer_active = 1'b1;
                end
            end

            default: sm_next = SM_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // FSM – sequential update
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sm               <= SM_IDLE;
            timer            <= 16'd0;
            timer_active     <= 1'b0;
            scl_o            <= 1'b1;
            sda_o            <= 1'b1;
            sda_dir          <= 1'b1;
            start_condition_req <= 1'b0;
            stop_condition_req  <= 1'b0;
        end else begin
            sm               <= sm_next;

            // timer handling
            if (timer_active) begin
                if (timer != 0) timer <= timer - 1;
                else          timer_active <= 1'b0;
            end

            // generate START condition when requested
            if (start_condition_req) begin
                // SDA falls while SCL stays high
                sda_o <= 1'b0;
            end

            // drive SCL based on state
            case (sm)
                SM_IDLE,
                SM_RESTART_REL,
                SM_START_SETUP,
                SM_START_LOW,
                SM_BIT_LOW,
                SM_ACK_LOW,
                SM_STOP_SETUP,
                SM_STOP_LOW: scl_o <= 1'b0; // pull low
                default:       scl_o <= 1'b1; // release
            endcase

            // drive SDA (open‑drain) – 0 pulls low, 1 releases
            case (sm)
                SM_RESTART_REL,
                SM_START_SETUP,
                SM_START_LOW,
                SM_BIT_LOW,
                SM_ACK_LOW,
                SM_STOP_SETUP,
                SM_STOP_LOW,
                SM_STOP_HIGH,
                SM_ARB_LOST: sda_o <= 1'b1; // released (will be overridden by condition below)
                default:      ;
            endcase

            // explicit SDA drive for data/ACK phases
            if (sm == SM_START_LOW) begin
                // start condition already generated by start_condition_req
                // keep SCL low after start
            end else if (sm == SM_BIT_LOW) begin
                sda_o <= sda_dir ? 1'b1 : 1'b0;
            end else if (sm == SM_ACK_LOW) begin
                sda_o <= sda_dir ? 1'b1 : 1'b0;
            end else if (sm == SM_STOP_SETUP) begin
                sda_o <= sda_dir ? 1'b1 : 1'b0;
            end else if (sm == SM_STOP_HIGH) begin
                sda_o <= sda_dir ? 1'b1 : 1'b0;
            end

            // ----------------------------------------------------------------
            // Arbitration lost detection (case 1)
            // ----------------------------------------------------------------
            // Detect when we intend to send a '1' (sda_o released) but the bus is pulled low
            // while the clock line is high.
            if (tip && (sda_o == 1'b1) && (sda_i == 1'b0) && scl_i) begin
                al       <= 1'b1;
                iflag    <= 1'b1;
                tip      <= 1'b0;
                sm       <= SM_ARB_LOST;
                timer    <= 16'd4; // release within 4 cycles
                timer_active <= 1'b1;
                scl_o    <= 1'b1;
                sda_o    <= 1'b1;
            end

            // ----------------------------------------------------------------
            // Arbitration lost detection (case 2) – unexpected STOP
            // ----------------------------------------------------------------
            // Detect a STOP condition on the bus when we are not the one generating it.
            // Rising edge of SDA while SCL is high.
            // Previous values are stored in registered signals.
            // (handled in separate block below)

            // ----------------------------------------------------------------
            // BUS busy detection from observed START/STOP conditions
            // ----------------------------------------------------------------
            // (handled in separate block below)

        end
    end

    // --------------------------------------------------------------------
    // Edge detection for SDA and START/STOP monitoring
    // --------------------------------------------------------------------
    logic prev_sda_i;
    always_ff @(posedge clk) begin
        if (rst) begin
            prev_sda_i <= 1'b1;
        end else begin
            prev_sda_i <= sda_i;
        end
    end

    // START detection (falling edge of SDA while SCL high) – set BUSY
    always_ff @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0;
        end else if (scl_i && prev_sda_i && !sda_i) begin
            busy <= 1'b1;
        end
    end

    // STOP detection (rising edge of SDA while SCL high) – clear BUSY if we did not cause it
    always_ff @(posedge clk) begin
        if (rst) begin
            ; // nothing
        end else if (scl_i && !prev_sda_i && sda_i) begin
            // If we were not driving SDA low during the rising edge, this is an external STOP
            if (sm != SM_STOP_HIGH) begin
                busy <= 1'b0;
                // If a command is in progress without a STOP request, this is arbitration lost
                if (tip && !cr.sto) begin
                    al    <= 1'b1;
                    iflag <= 1'b1;
                    tip   <= 1'b0;
                    sm    <= SM_ARB_LOST;
                    timer <= 16'd4;
                    timer_active <= 1'b1;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output (may be delayed up to 2 cycles – simple combinational is acceptable)
    // --------------------------------------------------------------------
    assign inta_o = iflag && ctr[6];

    // --------------------------------------------------------------------
    // Default output drive (open‑drain release is '1')
    // --------------------------------------------------------------------
    // scl_o and sda_o already driven in the FSM; no extra drivers needed.

endmodule
