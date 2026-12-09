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
    logic [15:0] prer;   // prescale register
    logic [7:0]  ctr;    // control register
    logic [7:0]  cr;     // command register (latched)
    logic [7:0]  txr;    // transmit register
    logic [7:0]  rxr;    // receive register (read‑only)
    // --------------------------------------------------------------------
    // Status bits (derived)
    // --------------------------------------------------------------------
    logic        iflag;  // IF  – interrupt flag
    logic        tip;   // TIP – transfer in progress
    logic        al;    // AL  – arbitration lost
    logic        busy;  // BUSY
    logic        rxack; // RxACK – acknowledge from slave (0 = ack)
    // --------------------------------------------------------------------
    // Control bits
    // --------------------------------------------------------------------
    logic        en;    // EN  – core enable
    logic        ien;   // IEN – interrupt enable
    assign en  = ctr[0];
    assign ien = ctr[1];
    // --------------------------------------------------------------------
    // State machine
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        SM_IDLE,
        SM_START,
        SM_WR,
        SM_RD,
        SM_ACK,          // capture ACK for write
        SM_ACK_SEND,    // ACK/NACK after read
        SM_STOP,
        SM_ARB_LOST
    } sm_t;
    sm_t   state, nxt_state;

    // --------------------------------------------------------------------
    // Counters and shift registers
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;        // 0‑7
    logic [7:0] shift_reg;      // holds txr during write
    // --------------------------------------------------------------------
    // Clock divider (generates internal scl toggle)
    // --------------------------------------------------------------------
    logic [15:0] clk_cnt;
    logic        scl_int;       // internal generated clock (toggle)
    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt <= 16'd0;
            scl_int <= 1'b1;
        end else if (en) begin
            if (clk_cnt == 16'd0) begin
                clk_cnt <= prer;
                scl_int <= ~scl_int;
            end else begin
                clk_cnt <= clk_cnt - 16'd1;
            end
        end else begin
            scl_int <= 1'b1;
            clk_cnt <= 16'd0;
        end
    end
    // --------------------------------------------------------------------
    // Edge detection for scl_i and sda_i (used for arbitration & ACK)
    // --------------------------------------------------------------------
    logic scl_i_d, sda_i_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_i_d <= 1'b1;
            sda_i_d <= 1'b1;
        end else begin
            scl_i_d <= scl_i;
            sda_i_d <= sda_i;
        end
    end
    wire scl_rising =  scl_i && !scl_i_d;
    wire scl_falling = !scl_i &&  scl_i_d;

    // --------------------------------------------------------------------
    // Bus interface (Wishbone‑like)
    // --------------------------------------------------------------------
    // one‑cycle acknowledge, data returned on reads
    logic bus_req;
    always_ff @(posedge clk) begin
        if (rst) begin
            bus_req <= 1'b0;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            // start a request when both cyc_i and stb_i are asserted
            if (cyc_i && stb_i && !bus_req) bus_req <= 1'b1;
            // generate ack one cycle later
            if (bus_req && !ack_o) begin
                ack_o <= 1'b1;
                // write side
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]   <= dat_i;
                        3'd1: prer[15:8]  <= dat_i;
                        3'd2: ctr         <= dat_i;
                        3'd3: txr         <= dat_i;
                        3'd4: cr          <= dat_i; // command latch
                        default: ;
                    endcase
                end else begin // read side
                    case (adr_i)
                        3'd0: dat_o <= prer[7:0];
                        3'd1: dat_o <= prer[15:8];
                        3'd2: dat_o <= ctr;
                        3'd3: dat_o <= rxr;      // receive register
                        3'd4: dat_o <= {iflag, tip, 3'b0, al, busy, rxack};
                        default: dat_o <= 8'h00;
                    endcase
                end
            end else begin
                ack_o <= 1'b0;
                if (ack_o) bus_req <= 1'b0; // clear request after ack pulse
            end
        end
    end
    // --------------------------------------------------------------------
    // Command latch (cr) handling – only when a write to CR occurs
    // --------------------------------------------------------------------
    logic        pending_cmd;
    logic [7:0]  pending_cr;
    always_ff @(posedge clk) begin
        if (rst) begin
            pending_cmd <= 1'b0;
            pending_cr  <= 8'h00;
        end else if (cyc_i && stb_i && we_i && ack_o && (adr_i == 3'd4)) begin
            pending_cmd <= 1'b1;
            pending_cr  <= dat_i;          // capture command word
        end else if (state == SM_IDLE) begin
            pending_cmd <= 1'b0;
        end
    end
    // --------------------------------------------------------------------
    // Arbitration‑lost detection
    // --------------------------------------------------------------------
    wire arbitration_lost = scl_i && (sda_o == 1'b1) && (sda_i == 1'b0);
    wire stop_detected    = scl_i && (sda_i && !sda_i_d); // rising SDA while SCL high
    // --------------------------------------------------------------------
    // State machine
    // --------------------------------------------------------------------
    always_comb begin
        // default assignments
        nxt_state = state;
        // defaults for outputs (open‑drain = release)
        scl_o = 1'b1;
        sda_o = 1'b1;
        // keep status defaults
        // (they are updated in sequential block)
        case (state)
            SM_IDLE: begin
                if (arbitration_lost) begin
                    nxt_state = SM_ARB_LOST;
                end else if (pending_cmd && en) begin
                    // clear pending flags as soon as we accept the command
                    // IACK handling
                    if (pending_cr[7]) iflag = 1'b0;
                    // start condition?
                    if (pending_cr[0]) begin // STA
                        nxt_state = SM_START;
                        tip = 1'b1;
                        busy = 1'b1;
                    end else if (pending_cr[3] || pending_cr[2]) begin
                        // write or read without explicit start
                        if (pending_cr[3]) begin
                            shift_reg = txr;
                            bit_cnt   = 3'd7;
                            nxt_state = SM_WR;
                        end else begin
                            bit_cnt   = 3'd7;
                            nxt_state = SM_RD;
                        end
                        tip  = 1'b1;
                        busy = 1'b1;
                    end else if (pending_cr[1]) begin // STO only
                        nxt_state = SM_STOP;
                        tip = 1'b1;
                        busy = 1'b1;
                    end else begin
                        // no operation – stay idle
                        nxt_state = SM_IDLE;
                    end
                end
            end
            // ----------------------------------------------------------------
            SM_START: begin
                // generate START: SDA falls while SCL high
                if (!scl_i) begin
                    // SCL already low – wait for it to go high again
                    nxt_state = SM_START;
                end else begin
                    // SCL high, pull SDA low
                    sda_o = 1'b0;
                    // After pulling SDA low, drive SCL low to begin clocking
                    if (scl_i) begin
                        scl_o = 1'b0;
                        // after low phase, release SCL (let it go high) and go to next phase
                        if (scl_falling) begin
                            // stay in START until SCL is released
                            nxt_state = SM_START;
                        end else begin
                            // now we can start data transfer
                            if (pending_cr[3]) begin
                                shift_reg = txr;
                                bit_cnt   = 3'd7;
                                nxt_state = SM_WR;
                            end else if (pending_cr[2]) begin
                                bit_cnt   = 3'd7;
                                nxt_state = SM_RD;
                            end else if (pending_cr[1]) begin
                                nxt_state = SM_STOP;
                            end else begin
                                // only START – end transaction
                                tip  = 1'b0;
                                busy = 1'b0;
                                nxt_state = SM_IDLE;
                            end
                        end
                    end
                end
            end
            // ----------------------------------------------------------------
            SM_WR: begin
                // drive data while SCL low
                if (!scl_i) begin
                    sda_o = shift_reg[bit_cnt];
                end
                // on rising edge, move to next bit
                if (scl_rising) begin
                    if (bit_cnt == 3'd0) begin
                        // last data bit transmitted – release SDA for ACK
                        sda_o = 1'b1;
                        nxt_state = SM_ACK;
                    end else begin
                        bit_cnt = bit_cnt - 3'd1;
                    end
                end
                // arbitration loss detection during write
                if (arbitration_lost) begin
                    nxt_state = SM_ARB_LOST;
                end
            end
            // ----------------------------------------------------------------
            SM_RD: begin
                // release SDA while SCL low (slave drives)
                if (!scl_i) begin
                    sda_o = 1'b1;
                end
                // sample data on rising edge
                if (scl_rising) begin
                    rxr[bit_cnt] = sda_i;
                    if (bit_cnt == 3'd0) begin
                        // after last bit, drive ACK/NACK during 9th pulse
                        if (pending_cr[4]) begin
                            // ACK==1 → NACK (release line)
                            sda_o = 1'b1;
                        end else begin
                            // ACK==0 → ACK (pull low)
                            sda_o = 1'b0;
                        end
                        nxt_state = SM_ACK_SEND;
                    end else begin
                        bit_cnt = bit_cnt - 3'd1;
                    end
                end
                // arbitration loss detection while reading
                if (arbitration_lost) begin
                    nxt_state = SM_ARB_LOST;
                end
            end
            // ----------------------------------------------------------------
            SM_ACK: begin
                // capture ACK from slave during 9th clock pulse (SCL high)
                if (scl_rising) begin
                    rxack = sda_i; // 0 = ACK, 1 = NACK
                    // command may finish or proceed to STOP
                    if (pending_cr[1]) begin
                        nxt_state = SM_STOP;
                    end else begin
                        tip  = 1'b0;
                        iflag = 1'b1;
                        busy = 1'b0;
                        nxt_state = SM_IDLE;
                    end
                end
                // arbitration loss detection while waiting for ACK
                if (arbitration_lost) begin
                    nxt_state = SM_ARB_LOST;
                end
            end
            // ----------------------------------------------------------------
            SM_ACK_SEND: begin
                // after we have driven ACK/NACK, wait for clock edge then possibly STOP
                if (scl_rising) begin
                    // release SDA after the ninth pulse
                    sda_o = 1'b1;
                    if (pending_cr[1]) begin
                        nxt_state = SM_STOP;
                    end else begin
                        tip  = 1'b0;
                        iflag = 1'b1;
                        busy = 1'b0;
                        nxt_state = SM_IDLE;
                    end
                end
                // arbitration loss while sending ACK/NACK
                if (arbitration_lost) begin
                    nxt_state = SM_ARB_LOST;
                end
            end
            // ----------------------------------------------------------------
            SM_STOP: begin
                // generate STOP: while SCL low keep SDA low, then release SCL high, then SDA high
                if (!scl_i) begin
                    sda_o = 1'b0; // ensure SDA low
                    scl_o = 1'b0; // keep clock low
                end else begin
                    // SCL high now – release it and then SDA
                    scl_o = 1'b1;
                    sda_o = 1'b1;
                    // command completed
                    tip  = 1'b0;
                    iflag = 1'b1;
                    busy = 1'b0;
                    nxt_state = SM_IDLE;
                end
                // arbitration loss detection during stop
                if (arbitration_lost) begin
                    nxt_state = SM_ARB_LOST;
                end
            end
            // ----------------------------------------------------------------
            SM_ARB_LOST: begin
                // arbitration lost – set flags, release bus, go idle
                al    = 1'b1;
                iflag = 1'b1;
                tip   = 1'b0;
                busy  = 1'b0;
                sda_o = 1'b1;
                scl_o = 1'b1;
                nxt_state = SM_IDLE;
            end
            default: nxt_state = SM_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential update of state and status registers
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= SM_IDLE;
            iflag   <= 1'b0;
            tip     <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            rxr     <= 8'h00;
            shift_reg <= 8'h00;
            bit_cnt <= 3'd0;
        end else begin
            state <= nxt_state;
            // status bits are already updated in combinational block
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output (may be delayed up to 2 cycles – modelled simply)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) inta_o <= 1'b0;
        else     inta_o <= (iflag && ien);
    end

    // --------------------------------------------------------------------
    // Default release of open‑drain outputs (if not driven by state machine)
    // --------------------------------------------------------------------
    // (Handled inside combinational block above)

endmodule
