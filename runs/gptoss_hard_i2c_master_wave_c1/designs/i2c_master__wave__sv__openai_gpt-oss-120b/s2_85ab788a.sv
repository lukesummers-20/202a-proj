module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active‑high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I²C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I²C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);
    //================================================================
    //  Register map
    //================================================================
    //  PRER – prescaler (16‑bit, split low/high)
    logic [15:0] prer;                 // reset = 0xFFFF
    //  CTR – control (EN, IEN)
    logic [7:0] ctr;                  // reset = 0x00
    //  TXR – transmit register (write)
    logic [7:0] txr;                  // reset = 0x00
    //  RXR – receive register (read)
    logic [7:0] rxr;                  // reset = 0x00
    //  SR – status register (read only)
    logic [7:0] sr;                   // reset = 0x00
    //  Command register latch (write only)
    logic [7:0] cr_latch;

    //================================================================
    //  Bit positions (constants)
    //================================================================
    localparam int EN_BIT  = 0;                      // CTR[0]
    localparam int IEN_BIT = 1;                      // CTR[1]

    // CR bits
    localparam int CR_IACK = 7;
    localparam int CR_ACK  = 4;
    localparam int CR_WR   = 3;
    localparam int CR_RD   = 2;
    localparam int CR_STO  = 1;
    localparam int CR_STA  = 0;

    // SR bits
    localparam int SR_IF    = 7;
    localparam int SR_TIP   = 6;
    localparam int SR_AL    = 2;
    localparam int SR_BUSY  = 1;
    localparam int SR_RXACK = 0;

    //================================================================
    //  Wishbone‑like bus interface
    //================================================================
    assign dat_o = (we_i) ? 8'd0 :            // read operation
                  (adr_i == 3'd3) ? rxr :
                  (adr_i == 3'd4) ? sr   :
                  8'd0;

    // one‑cycle acknowledge
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o   <= 1'b0;
        end else begin
            ack_o   <= 1'b0;
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
            end
        end
    end

    // Register write handling (sampled on ack_o)
    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            cr_latch<= 8'h00;
        end else if (ack_o && cyc_i && stb_i && we_i) begin
            case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: ctr         <= dat_i;
                3'd3: txr         <= dat_i;
                3'd4: begin
                    cr_latch <= dat_i;
                    // IACK – clear interrupt flag
                    if (dat_i[CR_IACK]) sr[SR_IF] <= 1'b0;
                end
                default: ; // no action
            endcase
        end
    end

    // Interrupt request (asynchronous to bus)
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= sr[SR_IF] && ctr[IEN_BIT];
        end
    end

    //================================================================
    //  I²C master state machine
    //================================================================
    typedef enum logic [2:0] {
        S_IDLE,
        S_START,
        S_BIT,
        S_ACK,
        S_STOP,
        S_DONE
    } state_t;

    state_t            state, nxt_state;
    logic [3:0]        bit_cnt;          // 0‑7 counting bits
    logic [15:0]       prescale_cnt;     // counts up to P = prer+1
    logic              scl_phase;        // 0 = low, 1 = high
    logic              cmd_start, cmd_stop, cmd_wr, cmd_rd, cmd_ack, cmd_iack;
    logic              arbitration_lost; // flag set when arbitration is lost

    // combinational decoding of latched command
    always_comb begin
        cmd_start = cr_latch[CR_STA];
        cmd_stop  = cr_latch[CR_STO];
        cmd_wr    = cr_latch[CR_WR];
        cmd_rd    = cr_latch[CR_RD];
        cmd_ack  = cr_latch[CR_ACK];
        cmd_iack = cr_latch[CR_IACK];
    end

    // prescale period (P) = PRER + 1  (minimum 3, guaranteed by software)
    logic [15:0] P;
    assign P = prer + 1'b1;

    //================================================================
    //  Sequential state transition
    //================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            state           <= S_IDLE;
            scl_o           <= 1'b1;
            sda_o           <= 1'b1;
            sr              <= 8'h00;
            rxr             <= 8'h00;
            prescale_cnt    <= 16'd0;
            scl_phase       <= 1'b1;   // start with high phase
            bit_cnt         <= 4'd0;
            arbitration_lost<= 1'b0;
        end else begin
            // default: keep outputs unless changed below
            scl_o           <= scl_o;
            sda_o           <= sda_o;

            // arbitration detection (only while we are master)
            if (!arbitration_lost && scl_i && (sda_o == 1'b1) && (sda_i == 1'b0) && (state != S_IDLE) && (state != S_DONE) && ctr[EN_BIT]) begin
                arbitration_lost <= 1'b1;
                sr[SR_AL]         <= 1'b1;          // arbitration lost
                sr[SR_IF]         <= 1'b1;          // interrupt flag
                sr[SR_TIP]        <= 1'b0;
                sr[SR_BUSY]       <= 1'b0;
                // release the bus immediately
                scl_o             <= 1'b1;
                sda_o             <= 1'b1;
                state             <= S_DONE;
            end

            // state machine
            case (state)
                S_IDLE: begin
                    // clear BUSY when idle
                    sr[SR_BUSY] <= 1'b0;
                    sr[SR_TIP]  <= 1'b0;
                    arbitration_lost <= 1'b0;
                    if (ctr[EN_BIT] && cr_latch != 8'h00) begin
                        // a new command has been written
                        sr[SR_BUSY] <= 1'b1;
                        sr[SR_TIP]  <= 1'b1;
                        // preload counters
                        prescale_cnt <= 16'd0;
                        scl_phase    <= 1'b1; // start with high (bus idle)
                        // decide next state
                        if (cmd_start) begin
                            state    <= S_START;
                        end else if (cmd_wr || cmd_rd) begin
                            bit_cnt  <= 4'd7;
                            state    <= S_BIT;
                        end else if (cmd_stop) begin
                            state    <= S_STOP;
                        end else begin
                            state    <= S_DONE; // nothing to do
                        end
                    end else begin
                        state <= S_IDLE;
                    end
                end

                // --------------------------------------------------------
                //  START condition : SDA goes low while SCL is high,
                //  then SCL is pulled low.
                // --------------------------------------------------------
                S_START: begin
                    // Phase 0 : ensure both lines released and high (already)
                    // Phase 1 : pull SDA low while SCL stays high
                    sda_o <= 1'b0;
                    // After at least one period, pull SCL low
                    if (prescale_cnt >= P) begin
                        scl_o <= 1'b0; // drive clock low
                        // move to first data bit
                        bit_cnt   <= 4'd7;
                        prescale_cnt <= 16'd0;
                        scl_phase <= 1'b0; // low phase for first bit
                        state     <= S_BIT;
                    end else begin
                        prescale_cnt <= prescale_cnt + 1'b1;
                    end
                end

                // --------------------------------------------------------
                //  Transmit / Receive a data byte (8 bits)
                // --------------------------------------------------------
                S_BIT: begin
                    // Clock generation – low phase then high phase, each >= P cycles
                    if (scl_phase == 1'b0) begin
                        // ----- LOW PHASE -----
                        // Drive SCL low (already low from previous state)
                        // Set SDA for write, release for read
                        if (cmd_wr) begin
                            sda_o <= txr[bit_cnt];
                        end else begin
                            sda_o <= 1'b1; // release line for read
                        end
                        if (prescale_cnt >= P) begin
                            prescale_cnt <= 16'd0;
                            scl_phase    <= 1'b1; // next will be high
                            scl_o        <= 1'b1; // release clock
                        end else begin
                            prescale_cnt <= prescale_cnt + 1'b1;
                        end
                    end else begin
                        // ----- HIGH PHASE -----
                        // Wait for possible clock‑stretching
                        if (!scl_i) begin
                            // slave is holding the clock low – stay in high phase
                            prescale_cnt <= 16'd0;
                        end else begin
                            if (prescale_cnt >= P) begin
                                // sample data on the rising edge (or while high)
                                if (cmd_rd) begin
                                    rxr[bit_cnt] <= sda_i;
                                end
                                // Prepare for next bit or ACK
                                if (bit_cnt == 0) begin
                                    // all 8 bits transmitted/received
                                    prescale_cnt <= 16'd0;
                                    scl_phase    <= 1'b0; // go to low for ACK pulse
                                    state        <= S_ACK;
                                end else begin
                                    bit_cnt      <= bit_cnt - 1'b1;
                                    // start next low phase
                                    prescale_cnt <= 16'd0;
                                    scl_phase    <= 1'b0;
                                end
                            end else begin
                                prescale_cnt <= prescale_cnt + 1'b1;
                            end
                        end
                    end
                end

                // --------------------------------------------------------
                //  ACK / NACK phase (9th clock pulse)
                // --------------------------------------------------------
                S_ACK: begin
                    if (scl_phase == 1'b0) begin
                        // ----- LOW PHASE -----
                        // For a write command the master releases SDA;
                        // for a read command it drives ACK/NACK as requested.
                        if (cmd_wr) begin
                            sda_o <= 1'b1; // release line
                        end else begin
                            sda_o <= cmd_ack ? 1'b1 : 1'b0; // ACK=1 → release, ACK=0 → pull low
                        end
                        if (prescale_cnt >= P) begin
                            prescale_cnt <= 16'd0;
                            scl_phase    <= 1'b1;
                            scl_o        <= 1'b1; // release clock
                        end else begin
                            prescale_cnt <= prescale_cnt + 1'b1;
                        end
                    end else begin
                        // ----- HIGH PHASE -----
                        if (!scl_i) begin
                            prescale_cnt <= 16'd0; // wait for stretch
                        end else if (prescale_cnt >= P) begin
                            // Capture ACK from slave after a write
                            if (cmd_wr) begin
                                sr[SR_RXACK] <= sda_i; // 0 = ACK, 1 = NO ACK
                            end else begin
                                sr[SR_RXACK] <= 1'b0; // not used for reads
                            end
                            // Transition after ACK pulse
                            if (cmd_stop) begin
                                // generate STOP after ACK
                                prescale_cnt <= 16'd0;
                                scl_phase    <= 1'b0; // ensure SCL low before STOP
                                state        <= S_STOP;
                            end else begin
                                state        <= S_DONE;
                            end
                        end else begin
                            prescale_cnt <= prescale_cnt + 1'b1;
                        end
                    end
                end

                // --------------------------------------------------------
                //  STOP condition : SDA rises while SCL is high
                // --------------------------------------------------------
                S_STOP: begin
                    // Ensure SCL is low, then release SCL, then release SDA
                    if (scl_phase == 1'b0) begin
                        // SCL low phase – release SDA first
                        sda_o <= 1'b1; // SDA released while SCL low
                        if (prescale_cnt >= P) begin
                            prescale_cnt <= 16'd0;
                            scl_o        <= 1'b1; // release clock line
                            scl_phase    <= 1'b1; // now high phase
                        end else begin
                            prescale_cnt <= prescale_cnt + 1'b1;
                        end
                    end else begin
                        // SCL high phase – ensure SCL really high (stretching handled)
                        if (!scl_i) begin
                            prescale_cnt <= 16'd0; // wait for stretch release
                        end else if (prescale_cnt >= P) begin
                            // SDA already released, STOP condition is now on bus
                            state        <= S_DONE;
                        end else begin
                            prescale_cnt <= prescale_cnt + 1'b1;
                        end
                    end
                end

                // --------------------------------------------------------
                //  Transaction complete
                // --------------------------------------------------------
                S_DONE: begin
                    sr[SR_IF]   <= 1'b1;   // set interrupt flag
                    sr[SR_TIP]  <= 1'b0;
                    sr[SR_BUSY] <= 1'b0;
                    // Release the bus
                    scl_o       <= 1'b1;
                    sda_o       <= 1'b1;
                    // Wait for next command
                    if (cr_latch != 8'h00) begin
                        // a new command was written while we were done – start it immediately
                        // (this mirrors the behaviour of writing a new command after the previous one finished)
                        // The command latch will be re‑examined in the next cycle.
                        state <= S_IDLE;
                    end else begin
                        state <= S_IDLE;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    //================================================================
    //  Status register bits (updated continuously)
    //================================================================
    // BIT positions are defined above; the status register is
    // directly driven by the state machine logic.
    // No extra logic is required here.

endmodule
