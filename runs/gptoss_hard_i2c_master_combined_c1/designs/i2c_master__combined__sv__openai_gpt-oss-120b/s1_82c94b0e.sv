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
    // Types and local parameters
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_START,
        ST_WR_BIT,    // write data bit
        ST_WR_ACK,    // write ack bit (receive ACK from slave)
        ST_RD_BIT,    // read data bit
        ST_RD_ACK,    // transmit ACK/NACK after read
        ST_STOP,
        ST_ARBIT_LOST,
        ST_WAIT      // waiting for clock stretch or high‑phase counter
    } fsm_state_t;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register
    logic [7:0]  cr_reg;        // command register (last written value)

    // status bits (SR)
    logic        tip;           // transfer in progress
    logic        iflag;         // interrupt flag
    logic        al;            // arbitration lost
    logic        busy;          // bus busy
    logic        rxack;         // acknowledge from slave (0=ack,1=nack)

    // internal FSM
    fsm_state_t  state, next_state;
    logic [2:0]   bitcnt;        // 0‑7 for byte bits
    logic [15:0] prescale_cnt;  // counts down P cycles
    logic        scl_phase;     // 0 = low phase (drive low), 1 = high phase (release)
    logic        sda_drv;       // value we drive on SDA (0=low,1=release)
    logic        scl_drv;       // value we drive on SCL (0=low,1=release)

    // command latched when a new command is accepted
    logic        cmd_sta, cmd_sto, cmd_wr, cmd_rd, cmd_ack;

    // ack generation for register bus
    logic        ack_reg;

    // previous bus values (for start/stop detection)
    logic        prev_scl_i, prev_sda_i;

    // ------------------------------------------------------------
    // Reset and simple registers
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer          <= 16'hFFFF;
            ctr           <= 8'h00;
            txr           <= 8'h00;
            rxr           <= 8'h00;
            cr_reg        <= 8'h00;
            tip           <= 1'b0;
            iflag         <= 1'b0;
            al            <= 1'b0;
            busy          <= 1'b0;
            rxack         <= 1'b0;

            state         <= ST_IDLE;
            scl_phase     <= 1'b0;
            prescale_cnt  <= 16'd0;
            scl_drv       <= 1'b1;
            sda_drv       <= 1'b1;

            ack_reg       <= 1'b0;
            prev_scl_i    <= 1'b1;
            prev_sda_i    <= 1'b1;
        end else begin
            // ------------------------------------------------
            // Register‑bus handling (simple single‑cycle ACK)
            // ------------------------------------------------
            // generate ack on first cycle the access is seen
            if (cyc_i && stb_i && !ack_reg) begin
                ack_reg <= 1'b1;
            end else begin
                ack_reg <= 1'b0;
            end
            ack_o <= ack_reg;

            // write registers (only on ack)
            if (ack_reg && we_i) begin
                unique case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: ctr         <= dat_i & 8'hC0; // only EN and IEN are writable
                    3'd3: txr         <= dat_i;
                    3'd4: begin
                        cr_reg <= dat_i;                // keep whole command byte
                        // IACK clears IF
                        if (dat_i[0]) iflag <= 1'b0;
                        // STA clears AL
                        if (dat_i[7]) al <= 1'b0;
                    end
                    default: ; // 5‑7 unused
                endcase
            end

            // read registers (dat_o is driven only when ack is asserted)
            if (ack_reg && !we_i) begin
                unique case (adr_i)
                    3'd0: dat_o <= prer[7:0];
                    3'd1: dat_o <= prer[15:8];
                    3'd2: dat_o <= ctr;
                    3'd3: dat_o <= rxr;
                    3'd4: dat_o <= {rxack, busy, al, 3'b0, tip, iflag};
                    default: dat_o <= 8'h00;
                endcase
            end

            // ------------------------------------------------
            // Detect START and STOP on the bus for BUSY flag
            // ------------------------------------------------
            // START: high->low transition of SDA while SCL is high
            if (prev_scl_i && prev_sda_i && scl_i && !sda_i) begin
                busy <= 1'b1;
            end
            // STOP: low->high transition of SDA while SCL is high
            if (prev_scl_i && !prev_sda_i && scl_i && sda_i) begin
                busy <= 1'b0;
            end
            prev_scl_i <= scl_i;
            prev_sda_i <= sda_i;

            // ------------------------------------------------
            // Command acceptance
            // ------------------------------------------------
            // a command is accepted only when EN=1 and TIP=0 (no transfer in progress)
            if (!tip && (cr_reg[7] || cr_reg[6] || cr_reg[5] || cr_reg[4]) && ctr[7]) begin
                // latch command bits
                cmd_sta <= cr_reg[7];
                cmd_sto <= cr_reg[6];
                cmd_wr  <= cr_reg[4];
                cmd_rd  <= cr_reg[5];
                cmd_ack <= cr_reg[3];
                tip     <= 1'b1;        // transfer now in progress
                // start FSM
                state   <= (cr_reg[7]) ? ST_START :
                           (cr_reg[4]) ? ST_WR_BIT :
                           (cr_reg[5]) ? ST_RD_BIT :
                                          (cr_reg[6]) ? ST_STOP : ST_IDLE;
                // reset counters
                prescale_cnt <= prer + 16'd1;
                scl_phase    <= 1'b0;   // start with low phase
                // initial driving values
                scl_drv      <= 1'b0;   // pull clock low for the first half‑period
                sda_drv      <= 1'b1;   // released (may be overridden later)
                bitcnt       <= 3'd7;   // start with MSB
            end else begin
                // ----------------------------------------------------------------
                // FSM: handle I2C bus actions (simplified timing, respects P cycles)
                // ----------------------------------------------------------------
                // default driver values (released) – they may be overridden in each state
                scl_drv <= 1'b1;
                sda_drv <= 1'b1;

                // hold the current state if we are in WAIT for stretch/high‑phase
                if (state == ST_WAIT) begin
                    // wait until the high phase counter expires
                    if (prescale_cnt != 16'd0) begin
                        prescale_cnt <= prescale_cnt - 16'd1;
                        // keep SCL released, wait for external line to be high
                        scl_drv <= 1'b1;
                    end else begin
                        // high phase finished, go to next FSM state
                        state <= next_state;
                    end
                end else begin
                    // normal operation
                    case (state)
                        ST_IDLE: begin
                            // nothing to do
                        end
                        ST_START: begin
                            // generate a START condition: SDA falls while SCL is high
                            // ensure both lines are released first
                            scl_drv <= 1'b1;
                            sda_drv <= 1'b1;
                            // wait at least one P cycle with both high
                            if (prescale_cnt == 16'd0) begin
                                prescale_cnt <= prer + 16'd1;
                                // now pull SDA low while SCL stays high
                                sda_drv <= 1'b0;
                                // stay in START for one low‑phase
                                state <= ST_WAIT;
                                next_state <= ST_WR_BIT; // after start we go to the first real operation
                            end else begin
                                prescale_cnt <= prescale_cnt - 16'd1;
                            end
                        end
                        ST_WR_BIT: begin
                            // write one data bit (including ninth ACK bit)
                            // low phase: drive SDA according to current bit
                            if (!scl_phase) begin
                                // low phase
                                scl_drv <= 1'b0; // pull clock low
                                sda_drv <= txr[bitcnt] ? 1'b1 : 1'b0;
                                // after P cycles move to high phase
                                if (prescale_cnt == 16'd0) begin
                                    prescale_cnt <= prer + 16'd1;
                                    scl_phase   <= 1'b1;
                                end else begin
                                    prescale_cnt <= prescale_cnt - 16'd1;
                                end
                            end else begin
                                // high phase – release clock, sample ACK after 8th bit
                                scl_drv <= 1'b1; // release clock
                                // wait for external clock to be high
                                if (!scl_i) begin
                                    // stretch – stay in high phase
                                    // do nothing, keep waiting
                                end else begin
                                    // clock is high, count high period
                                    if (prescale_cnt == 16'd0) begin
                                        // complete this bit
                                        // after the 8th bit we need to capture ACK
                                        if (bitcnt == 3'd0) begin
                                            // ninth bit – capture ACK from slave
                                            rxack <= sda_i; // 0 = ack, 1 = not‑ack
                                            // decide next action
                                            if (cmd_sto) begin
                                                state <= ST_STOP;
                                            end else begin
                                                // keep SCL low and wait for next command
                                                tip   <= 1'b0;
                                                iflag <= 1'b1; // command completed
                                                state <= ST_IDLE;
                                            end
                                        end else begin
                                            // move to next data bit
                                            bitcnt   <= bitcnt - 3'd1;
                                            scl_phase <= 1'b0;
                                            prescale_cnt <= prer + 16'd1;
                                        end
                                    end else begin
                                        prescale_cnt <= prescale_cnt - 16'd1;
                                    end
                                end
                            end
                        end
                        ST_RD_BIT: begin
                            // read one data bit from slave
                            if (!scl_phase) begin
                                // low phase – release SDA (master does not drive)
                                scl_drv <= 1'b0; // pull clock low
                                sda_drv <= 1'b1; // release data line
                                if (prescale_cnt == 16'd0) begin
                                    prescale_cnt <= prer + 16'd1;
                                    scl_phase   <= 1'b1;
                                end else begin
                                    prescale_cnt <= prescale_cnt - 16'd1;
                                end
                            end else begin
                                // high phase – sample SDA
                                scl_drv <= 1'b1; // release clock
                                if (!scl_i) begin
                                    // stretch – stay
                                end else begin
                                    if (prescale_cnt == 16'd0) begin
                                        // capture bit
                                        rxr[bitcnt] <= sda_i;
                                        if (bitcnt == 3'd0) begin
                                            // all 8 bits received – next is ACK/NACK
                                            state <= ST_RD_ACK;
                                        end else begin
                                            bitcnt    <= bitcnt - 3'd1;
                                            scl_phase <= 1'b0;
                                            prescale_cnt <= prer + 16'd1;
                                        end
                                    end else begin
                                        prescale_cnt <= prescale_cnt - 16'd1;
                                    end
                                end
                            end
                        end
                        ST_RD_ACK: begin
                            // transmit ACK (or NACK) after a read
                            if (!scl_phase) begin
                                // low phase – drive SDA according to cmd_ack (0=ACK pulls low)
                                scl_drv <= 1'b0;
                                sda_drv <= cmd_ack ? 1'b1 : 1'b0;
                                if (prescale_cnt == 16'd0) begin
                                    prescale_cnt <= prer + 16'd1;
                                    scl_phase   <= 1'b1;
                                end else begin
                                    prescale_cnt <= prescale_cnt - 16'd1;
                                end
                            end else begin
                                // high phase – release clock
                                scl_drv <= 1'b1;
                                if (!scl_i) begin
                                    // stretch – stay
                                end else begin
                                    if (prescale_cnt == 16'd0) begin
                                        // ACK/NACK bit done
                                        if (cmd_sto) begin
                                            state <= ST_STOP;
                                        end else begin
                                            tip   <= 1'b0;
                                            iflag <= 1'b1;
                                            state <= ST_IDLE;
                                        end
                                    end else begin
                                        prescale_cnt <= prescale_cnt - 16'd1;
                                    end
                                end
                            end
                        end
                        ST_STOP: begin
                            // generate STOP condition: SDA rises while SCL is high
                            // ensure SDA low while SCL low first
                            if (!scl_phase) begin
                                // low phase – both lines low
                                scl_drv <= 1'b0;
                                sda_drv <= 1'b0;
                                if (prescale_cnt == 16'd0) begin
                                    prescale_cnt <= prer + 16'd1;
                                    scl_phase   <= 1'b1; // go to high phase
                                end else begin
                                    prescale_cnt <= prescale_cnt - 16'd1;
                                end
                            end else begin
                                // high phase – release clock, then release data (STOP edge)
                                scl_drv <= 1'b1; // release clock, wait for external high
                                if (!scl_i) begin
                                    // stretch – stay
                                end else begin
                                    if (prescale_cnt == 16'd0) begin
                                        // after high period release SDA
                                        sda_drv <= 1'b1; // SDA rises -> STOP
                                        // transaction finished
                                        tip   <= 1'b0;
                                        iflag <= 1'b1;
                                        state <= ST_IDLE;
                                    end else begin
                                        prescale_cnt <= prescale_cnt - 16'd1;
                                    end
                                end
                            end
                        end
                        ST_ARBIT_LOST: begin
                            // release both lines for up to 4 cycles, then go idle
                            scl_drv <= 1'b1;
                            sda_drv <= 1'b1;
                            if (prescale_cnt == 16'd0) begin
                                tip   <= 1'b0;
                                al    <= 1'b1;
                                iflag <= 1'b1;
                                state <= ST_IDLE;
                            end else begin
                                prescale_cnt <= prescale_cnt - 16'd1;
                            end
                        end
                        default: begin
                            state <= ST_IDLE;
                        end
                    endcase
                end
            end

            // ------------------------------------------------
            // Arbitration loss detection (first case)
            // ------------------------------------------------
            // Detect when we are trying to send a '1' (sda_drv = 1) but the bus is pulled low
            // while SCL is high.
            if (scl_i && sda_drv && !sda_i && (state == ST_WR_BIT || state == ST_RD_ACK)) begin
                // arbitration lost
                state       <= ST_ARBIT_LOST;
                prescale_cnt <= 16'd4; // release within 4 cycles
            end

            // ------------------------------------------------
            // Arbitration loss detection (STOP seen by another master)
            // ------------------------------------------------
            // Detect a STOP edge while we are not generating STOP
            if (prev_scl_i && !prev_sda_i && scl_i && sda_i && (state != ST_STOP)) begin
                state       <= ST_ARBIT_LOST;
                prescale_cnt <= 16'd4;
            end

            // ------------------------------------------------
            // Interrupt output
            // ------------------------------------------------
            inta_o <= iflag && ctr[6];

            // Drive the open‑drain outputs
            scl_o <= scl_drv;
            sda_o <= sda_drv;
        end
    end

endmodule
