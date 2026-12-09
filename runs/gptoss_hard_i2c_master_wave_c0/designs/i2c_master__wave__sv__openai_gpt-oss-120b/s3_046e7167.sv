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
    //================================================================
    //  Register map
    //================================================================
    // 0 : PRER low byte
    // 1 : PRER high byte
    // 2 : CTR
    // 3 : TXR (write) / RXR (read)
    // 4 : CR / SR
    // 5-7 : unused
    //================================================================
    logic [15:0] prer;               // prescale register
    logic [7:0]  ctr;                // control register (EN=bit7, IEN=bit6)
    logic [7:0]  txr;                // transmit register
    logic [7:0]  rxr;                // receive register (read‑only)
    logic [7:0]  cr;                 // command register (write‑only)
    logic [7:0]  sr;                 // status register (read‑only)

    // status bits (SR) – layout per diagram 4
    logic        IF;   // bit7 – interrupt flag
    logic        TIP;  // bit6 – transfer in progress
    logic        AL;   // bit2 – arbitration lost
    logic        BUSY; // bit1 – bus busy
    logic        RxACK;// bit0 – ACK received after a write (0=ACK,1=NACK)

    //================================================================
    //  Wishbone‑like register interface
    //================================================================
    //  Single‑cycle acknowledge as required by diagram 1
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
        end else begin
            // generate ack one cycle after request
            ack_o <= (cyc_i & stb_i) ? 1'b1 : 1'b0;
        end
    end

    // writeable registers
    always_ff @(posedge clk) begin
        if (rst) begin
            prer          <= 16'hFFFF;
            ctr           <= 8'h00;
            txr           <= 8'h00;
            cr            <= 8'h00;
            IF            <= 1'b0;
            AL            <= 1'b0;
            RxACK         <= 1'b0;
        end else if (cyc_i && stb_i && we_i && ack_o) begin
            case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: ctr         <= dat_i;
                3'd3: txr         <= dat_i;
                3'd4: begin
                          // IACK clears IF (and only IF)
                          if (dat_i[7]) IF <= 1'b0;
                          // command bits are latched separately in command FSM
                          cr <= dat_i;
                      end
                default: ; // unused addresses
            endcase
        end
    end

    // read data
    always_comb begin
        case (adr_i)
            3'd0: dat_o = prer[7:0];
            3'd1: dat_o = prer[15:8];
            3'd2: dat_o = ctr;
            3'd3: dat_o = rxr;          // receive register
            3'd4: dat_o = sr;           // status register
            default: dat_o = 8'h00;
        endcase
    end

    //================================================================
    //  Status register assembly
    //================================================================
    assign sr = { IF, TIP, 3'b0, AL, BUSY, RxACK };

    // interrupt output (IF && IEN) – may be delayed up to two cycles
    logic ien;
    assign ien = ctr[6];
    always_ff @(posedge clk) begin
        if (rst) inta_o <= 1'b0;
        else     inta_o <= IF & ien;
    end

    //================================================================
    //  Core control signals
    //================================================================
    logic enable;
    assign enable = ctr[7]; // EN bit

    // decode command register bits (CR)
    // Bit positions: [7]=IACK, [6:5]=0, [4]=ACK, [3]=WR, [2]=RD, [1]=STO, [0]=STA
    logic cr_sta, cr_sto, cr_wr, cr_rd, cr_ack;
    always_comb begin
        cr_sta = cr[0];
        cr_sto = cr[1];
        cr_rd  = cr[2];
        cr_wr  = cr[3];
        cr_ack = cr[4];
    end

    //================================================================
    //  I2C bus controller – state machine
    //================================================================
    typedef enum logic [2:0] {
        S_IDLE,
        S_START,
        S_BIT,      // transmit or receive a data bit
        S_ACK,      // ACK/NACK phase after a read
        S_STOP
    } fsm_state_t;

    fsm_state_t state, nxt_state;

    // prescale counter – generates half‑clock tick
    logic [15:0] cnt;
    logic        scl_tick;          // one pulse per half period
    always_ff @(posedge clk) begin
        if (rst) begin
            cnt      <= 16'd0;
            scl_tick <= 1'b0;
        end else if (enable) begin
            if (cnt == 16'd0) begin
                cnt      <= prer;
                scl_tick <= 1'b1;
            end else begin
                cnt      <= cnt - 16'd1;
                scl_tick <= 1'b0;
            end
        end else begin
            cnt      <= 16'd0;
            scl_tick <= 1'b0;
        end
    end

    // internal clock (SCL) – 0 = low, 1 = high
    logic scl_int;
    always_ff @(posedge clk) begin
        if (rst) scl_int <= 1'b1;      // bus idle = high
        else if (scl_tick) scl_int <= ~scl_int;
    end

    // bit counter (0..7)
    logic [2:0] bit_cnt;

    // shift register for TX/RX
    logic [7:0] shift_reg;

    // flags for arbitration lost detection
    logic arb_lost;

    //================================================================
    //  Edge detection on bus lines (for start/stop detection and
    //  arbitration monitoring)
    //================================================================
    logic sda_i_d, scl_i_d;
    always_ff @(posedge clk) begin
        sda_i_d <= sda_i;
        scl_i_d <= scl_i;
    end

    // Start condition: SDA falls while SCL high
    wire start_cond = (scl_i_d == 1'b1) && (sda_i_d == 1'b1) && (sda_i == 1'b0);
    // Stop condition: SDA rises while SCL high
    wire stop_cond  = (scl_i_d == 1'b1) && (sda_i_d == 1'b0) && (sda_i == 1'b1);

    //================================================================
    //  Arbitration lost detection (only while we drive SDA)
    //================================================================
    // We lose arbitration when we try to send a '1' (release SDA) but
    // the bus is pulled low by another master while SCL is high.
    wire try_high = (state == S_BIT) && (scl_int == 1'b0) && (shift_reg[7-bit_cnt] == 1'b1);
    assign arb_lost = try_high && (scl_i == 1'b1) && (sda_i == 1'b0);

    //================================================================
    //  State machine
    //================================================================
    // Combinatorial next‑state logic
    always_comb begin
        nxt_state = state;
        case (state)
            S_IDLE: begin
                if (!enable) begin
                    nxt_state = S_IDLE;
                end else if (cr_sta || cr_wr || cr_rd) begin
                    nxt_state = S_START;
                end else if (start_cond) begin
                    // another master started a transfer – just monitor BUSY
                    nxt_state = S_IDLE;
                end
            end

            S_START: begin
                // after releasing SDA low and pulling SCL low we start bit phase
                if (scl_tick && scl_int == 1'b0)   // after low phase
                    nxt_state = S_BIT;
            end

            S_BIT: begin
                if (scl_tick && scl_int == 1'b1) begin
                    // rising edge – data sampled or transmitted
                    if (bit_cnt == 3'd7) begin
                        // last data bit done – go to ACK/NACK phase
                        if (cr_rd)  nxt_state = S_ACK;    // master reads → needs to ACK/NACK
                        else       nxt_state = (cr_sto) ? S_STOP : S_IDLE;
                    end else begin
                        nxt_state = S_BIT; // stay in BIT, next bit will be processed
                    end
                end
            end

            S_ACK: begin
                // master generates ACK (or NACK) after a read
                if (scl_tick && scl_int == 1'b0) begin
                    // after ACK/NACK low phase, possibly STOP
                    nxt_state = (cr_sto) ? S_STOP : S_IDLE;
                end
            end

            S_STOP: begin
                // STOP generation takes two half‑cycles
                if (scl_tick && scl_int == 1'b1) begin
                    nxt_state = S_IDLE;
                end
            end

            default: nxt_state = S_IDLE;
        endcase

        // immediate abort on arbitration loss
        if (arb_lost) nxt_state = S_IDLE;
    end

    // Sequential state update
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            bit_cnt      <= 3'd0;
            shift_reg    <= 8'h00;
            TIP          <= 1'b0;
            IF           <= 1'b0;
            AL           <= 1'b0;
            BUSY         <= 1'b0;
            RxACK        <= 1'b0;
            scl_o        <= 1'b1;
            sda_o        <= 1'b1;
        end else begin
            // ------------------------------------------------------------
            //  Bus monitoring (start/stop detection)
            // ------------------------------------------------------------
            if (start_cond) BUSY <= 1'b1;
            if (stop_cond)  BUSY <= 1'b0;

            // ------------------------------------------------------------
            //  Arbitration loss handling
            // ------------------------------------------------------------
            if (arb_lost) begin
                AL   <= 1'b1;
                IF   <= 1'b1;
                TIP  <= 1'b0;
                // release both lines
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                // stay idle
                state <= S_IDLE;
            end else begin
                // --------------------------------------------------------
                //  Normal state machine actions
                // --------------------------------------------------------
                state <= nxt_state;

                case (state)
                    S_IDLE: begin
                        // ready for a new command
                        if (enable && (cr_sta || cr_wr || cr_rd)) begin
                            // start of a transfer
                            TIP <= 1'b1;
                            // prepare shift register
                            if (cr_wr) shift_reg <= txr;
                            else       shift_reg <= 8'hFF; // dummy for read
                            bit_cnt   <= 3'd0;
                        end
                    end

                    S_START: begin
                        // generate START condition
                        // SDA low while SCL high, then pull SCL low
                        sda_o <= 1'b0;      // pull SDA low
                        scl_o <= 1'b1;      // keep SCL released (high)
                        if (scl_tick && scl_int == 1'b0) begin
                            // after we have driven SCL low, release SDA for data
                            scl_o <= 1'b0;  // pull SCL low
                        end
                    end

                    S_BIT: begin
                        // drive data on SDA when SCL low
                        if (scl_tick && scl_int == 1'b0) begin
                            // set SDA according to current data bit
                            if (cr_wr) begin
                                // transmit (0 = pull low, 1 = release)
                                sda_o <= shift_reg[7-bit_cnt] ? 1'b1 : 1'b0;
                            end else begin
                                // receive – release SDA (high‑Z) to let slave drive
                                sda_o <= 1'b1;
                            end
                        end

                        // sample data on rising edge of SCL
                        if (scl_tick && scl_int == 1'b1) begin
                            if (cr_rd) begin
                                // capture incoming bit
                                rxr[7-bit_cnt] <= sda_i;
                            end else begin
                                // shift register left for next bit (optional)
                            end
                            if (bit_cnt == 3'd7) begin
                                // completed 8 data bits
                                // prepare ACK/NACK handling
                                if (cr_wr) begin
                                    // after a write we need to capture ACK from slave
                                    // release SDA for the 9th clock pulse
                                    sda_o <= 1'b1;
                                end
                                // count next bits
                            end
                            bit_cnt <= bit_cnt + 3'd1;
                        end

                        // ninth clock pulse (ACK/NACK) for a write
                        if (cr_wr && bit_cnt == 3'd8 && scl_tick && scl_int == 1'b1) begin
                            // sample slave ACK (0 = ACK)
                            RxACK <= sda_i;
                            IF    <= 1'b1;
                            TIP   <= 1'b0;
                        end
                    end

                    S_ACK: begin
                        // master generates ACK/NACK after a read
                        // ACK bit is controlled by cr_ack (0 = ACK, 1 = NACK)
                        if (scl_tick && scl_int == 1'b0) begin
                            sda_o <= cr_ack ? 1'b1 : 1'b0; // NACK => release, ACK => pull low
                        end
                        if (scl_tick && scl_int == 1'b1) begin
                            // ACK/NACK sent, command finished
                            IF  <= 1'b1;
                            TIP <= 1'b0;
                        end
                    end

                    S_STOP: begin
                        // generate STOP condition
                        if (scl_tick && scl_int == 1'b0) begin
                            sda_o <= 1'b0;   // SDA low while SCL low
                            scl_o <= 1'b0;   // SCL low
                        end else if (scl_tick && scl_int == 1'b1) begin
                            scl_o <= 1'b1;   // release SCL (goes high)
                        end else if (scl_tick && scl_int == 1'b0) begin
                            // after SCL high, release SDA
                            sda_o <= 1'b1;   // SDA released (high)
                        end
                        // command completed
                        IF  <= 1'b1;
                        TIP <= 1'b0;
                    end

                    default: ;
                endcase
            end
        end
    end

    //================================================================
    //  Output drivers when core is disabled
    //================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
        end else if (!enable) begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
        end
    end

endmodule
