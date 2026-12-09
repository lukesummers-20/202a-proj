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
    //===================================================================
    //  Register definitions
    //===================================================================
    // PRER – prescale register (16‑bit, split in two byte‑wide registers)
    logic [15:0] prer;
    // CTR – control register
    logic [7:0]  ctr;          // bit0 = EN, bit1 = IEN
    // TXR – transmit register
    logic [7:0]  txr;
    // RXR – receive register
    logic [7:0]  rxr;
    // CR – command register (write‑only)
    logic [7:0]  cr;
    // SR – status register (read‑only)
    typedef struct packed {
        logic IF;      // bit7
        logic TIP;     // bit6
        logic [2:0] _0; // bits5‑3
        logic AL;      // bit2
        logic BUSY;    // bit1
        logic RxACK;   // bit0
    } sr_t;
    sr_t sr, sr_next;

    //===================================================================
    //  Bus interface (register file)
    //===================================================================
    logic        bus_req;          // a new bus cycle seen
    logic        bus_req_d;        // delayed version for ack generation
    logic [7:0]  bus_rdata;
    logic        bus_ack;          // one‑cycle acknowledge pulse

    // Detect a new bus transaction (cyc_i && stb_i)
    assign bus_req = cyc_i & stb_i;

    // One‑cycle acknowledge pulse (must be high for exactly one cycle)
    always_ff @(posedge clk) begin
        if (rst) begin
            bus_req_d <= 1'b0;
            bus_ack   <= 1'b0;
        end else begin
            bus_req_d <= bus_req;
            bus_ack   <= bus_req & ~bus_req_d; // rise of request
        end
    end
    assign ack_o = bus_ack;

    // Register read‑logic
    always_comb begin
        bus_rdata = 8'hxx;
        unique case (adr_i)
            3'd0: bus_rdata = prer[7:0];          // PRER low byte
            3'd1: bus_rdata = prer[15:8];         // PRER high byte
            3'd2: bus_rdata = ctr;               // CTR
            3'd3: bus_rdata = txr;               // TXR (write‑only, but some cores allow read of RXR)
            3'd4: bus_rdata = sr;                // SR (read)
            default: bus_rdata = 8'h00;
        endcase
    end

    // Register write‑logic (synchronous)
    always_ff @(posedge clk) begin
        if (rst) begin
            prer  <= 16'hFFFF;
            ctr   <= 8'h00;
            txr   <= 8'h00;
            rxr   <= 8'h00;
            cr    <= 8'h00;
            sr    <= '{default:0};
        end else begin
            // write accesses
            if (bus_req && we_i) begin
                unique case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: ctr         <= dat_i;
                    3'd3: txr         <= dat_i;
                    // address 4 (CR) is write‑only
                    3'd4: cr          <= dat_i;
                    default: ;
                endcase
            end
            // read data output
            dat_o <= bus_rdata;

            // status register updates (handled later in state machine)
            sr <= sr_next;
        end
    end

    //===================================================================
    //  Command decoding
    //===================================================================
    // Command bits from CR
    logic IACK, STA, WR, RD, STO, ACK;
    assign IACK = cr[7];
    assign STA  = cr[6];
    assign WR   = cr[5];
    assign RD   = cr[4];
    assign STO  = cr[3];
    assign ACK  = cr[2]; // only meaningful for read commands

    //===================================================================
    //  I2C operation state machine
    //===================================================================
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,          // generate START
        S_WR_BIT,        // transmit one data bit (WR)
        S_WR_ACK,        // receive ACK after byte transmitted
        S_RD_BIT,        // receive one data bit (RD)
        S_RD_ACK,        // transmit ACK/NACK after byte received
        S_STOP,          // generate STOP
        S_WAIT           // wait for external conditions (clock stretch, arbitration)
    } i2c_state_t;

    i2c_state_t   state, state_next;
    logic [2:0]    bit_cnt;          // counts bits 7..0
    logic [7:0]    shift_reg;        // TX/RX shift register
    logic          scl_int;          // internal generated clock (0=low,1=high)
    logic [15:0]   clk_cnt;          // prescale counter
    logic [15:0]   clk_reload;       // prer + 1
    logic          scl_o_drv;        // internal driver (0 = pull low, 1 = release)
    logic          sda_o_drv;        // internal driver (0 = pull low, 1 = release)

    // Prescale reload value (PRER + 1)
    assign clk_reload = prer + 16'd1;

    // ------------------------------------------------------------------
    // Clock generator for SCL (low / high phases)
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt  <= 16'd0;
            scl_int  <= 1'b1; // start high (bus idle)
        end else begin
            if (clk_cnt == 16'd0) begin
                clk_cnt <= clk_reload;
                scl_int <= ~scl_int; // toggle phase
            end else begin
                clk_cnt <= clk_cnt - 16'd1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Arbitration detection – simple version
    // ------------------------------------------------------------------
    logic arb_lost;
    // If we are trying to drive a HIGH (release) but the bus is pulled LOW
    // while the clock is HIGH, we lost arbitration.
    assign arb_lost = (sda_o_drv == 1'b1) && (sda_i == 1'b0) && (scl_i == 1'b1) && (sr.TIP);

    // ------------------------------------------------------------------
    // State machine – sequential
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'h00;
            scl_o_drv  <= 1'b1; // released
            sda_o_drv  <= 1'b1; // released
            sr_next    <= '{default:0};
        end else begin
            state      <= state_next;
            // default next SR (will be overridden where needed)
            sr_next    <= sr;
            // default drivers (released)
            scl_o_drv  <= 1'b1;
            sda_o_drv  <= 1'b1;

            // handle IACK (interrupt clear) irrespective of state
            if (IACK) sr_next.IF <= 1'b0;

            // state actions
            unique case (state)
                S_IDLE: begin
                    // clear status bits that are not persistent
                    sr_next.TIP   <= 1'b0;
                    sr_next.AL    <= 1'b0;
                    sr_next.RxACK <= 1'b0;
                    if (ctr[0] && (STA || WR || RD || STO)) begin
                        // new command accepted (EN must be high)
                        sr_next.TIP   <= 1'b1;
                        sr_next.BUSY  <= STA | WR | RD | STO ? 1'b1 : 1'b0;
                        // load shift register for write commands
                        if (WR) begin
                            shift_reg <= txr;
                            bit_cnt   <= 3'd7;
                        end else if (RD) begin
                            bit_cnt   <= 3'd7;
                            shift_reg <= 8'h00;
                        end
                    end
                end
                // ----------------------------------------------------------
                // START condition – SDA goes low while SCL is high
                // ----------------------------------------------------------
                S_START: begin
                    scl_o_drv <= 1'b1; // keep SCL released (high)
                    sda_o_drv <= 1'b0; // pull SDA low
                    // after one clock phase we move to next state
                    if (scl_int) begin // ensure we are in high phase
                        if (WR)       state_next = S_WR_BIT;
                        else if (RD)  state_next = S_RD_BIT;
                        else if (STO) state_next = S_STOP;
                        else          state_next = S_IDLE;
                    end
                end
                // ----------------------------------------------------------
                // Transmit a data bit (WR)
                // ----------------------------------------------------------
                S_WR_BIT: begin
                    // data line is set during low phase
                    if (!scl_int) begin // low phase
                        sda_o_drv <= shift_reg[bit_cnt]; // drive bit
                        scl_o_drv <= 1'b0; // pull clock low
                    end else begin // high phase – let slave sample
                        scl_o_drv <= 1'b1; // release clock (high)
                        // keep SDA stable
                        if (bit_cnt == 0) begin
                            state_next = S_WR_ACK;
                        end
                        bit_cnt <= bit_cnt - 3'd1;
                    end
                end
                // ----------------------------------------------------------
                // Receive ACK after a written byte
                // ----------------------------------------------------------
                S_WR_ACK: begin
                    // release SDA (master does not drive ACK)
                    sda_o_drv <= 1'b1;
                    if (!scl_int) begin
                        scl_o_drv <= 1'b0; // drive low for ACK clock
                    end else begin
                        scl_o_drv <= 1'b1; // release clock high
                        // sample slave ACK during high phase
                        sr_next.RxACK <= sda_i; // 0 = ACK, 1 = NACK
                        // Command complete unless a repeated start or stop follows
                        if (STO)  state_next = S_STOP;
                        else if (STA) state_next = S_START;
                        else    state_next = S_IDLE;
                    end
                end
                // ----------------------------------------------------------
                // Receive a data bit (RD)
                // ----------------------------------------------------------
                S_RD_BIT: begin
                    // master releases SDA during low phase to allow slave to drive
                    sda_o_drv <= 1'b1;
                    if (!scl_int) begin
                        scl_o_drv <= 1'b0; // pull clock low
                    end else begin
                        scl_o_drv <= 1'b1; // release clock high
                        // sample data bit
                        shift_reg[bit_cnt] <= sda_i;
                        if (bit_cnt == 0) begin
                            state_next = S_RD_ACK;
                        end
                        bit_cnt <= bit_cnt - 3'd1;
                    end
                end
                // ----------------------------------------------------------
                // Send ACK/NACK after a read byte
                // ----------------------------------------------------------
                S_RD_ACK: begin
                    // Master drives ACK/NACK during low phase
                    if (!scl_int) begin
                        scl_o_drv <= 1'b0; // clock low
                        sda_o_drv <= ACK ? 1'b1 : 1'b0; // NACK = release, ACK = pull low
                    end else begin
                        scl_o_drv <= 1'b1; // clock high
                        // after this phase command finishes
                        rxr <= shift_reg; // capture received byte
                        if (STO) state_next = S_STOP;
                        else if (STA) state_next = S_START;
                        else state_next = S_IDLE;
                    end
                end
                // ----------------------------------------------------------
                // STOP condition – SDA rises while SCL is high
                // ----------------------------------------------------------
                S_STOP: begin
                    // Ensure clock is high
                    scl_o_drv <= 1'b1;
                    // Release SDA first while SCL high, then pull low then release -> simplified:
                    sda_o_drv <= 1'b0; // pull low (ensure low)
                    if (scl_int) begin
                        // Now release SDA to generate STOP
                        sda_o_drv <= 1'b1;
                        // command finished
                        state_next = S_IDLE;
                        sr_next.BUSY <= 1'b0;
                        sr_next.IF   <= 1'b1; // set interrupt flag
                    end
                end
                // ----------------------------------------------------------
                // WAIT – used for arbitration loss or clock stretch
                // ----------------------------------------------------------
                S_WAIT: begin
                    // Keep lines released; wait for conditions to clear
                    if (!arb_lost) begin
                        // recover to idle
                        state_next = S_IDLE;
                        sr_next.AL  <= 1'b1;
                        sr_next.IF  <= 1'b1;
                        sr_next.BUSY <= 1'b0;
                    end
                end
                default: begin
                    state_next = S_IDLE;
                end
            endcase

            // Arbitration loss detection – move to WAIT state
            if (arb_lost && (state != S_WAIT)) begin
                state_next = S_WAIT;
                sr_next.AL  <= 1'b1;
                sr_next.IF  <= 1'b1;
                sr_next.TIP <= 1'b0;
                sr_next.BUSY <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------------
    always_comb begin
        state_next = state;
        unique case (state)
            S_IDLE: begin
                if (ctr[0] && (STA || WR || RD || STO)) begin
                    // generate START if requested, otherwise go directly to the operation
                    if (STA) state_next = S_START;
                    else if (WR) state_next = S_WR_BIT;
                    else if (RD) state_next = S_RD_BIT;
                    else if (STO) state_next = S_STOP;
                end
            end
            S_START: begin
                // stay in START for at least one high phase
                if (scl_int) begin
                    if (WR)       state_next = S_WR_BIT;
                    else if (RD)  state_next = S_RD_BIT;
                    else if (STO) state_next = S_STOP;
                    else          state_next = S_IDLE;
                end
            end
            default: ; // other states handled in sequential block
        endcase
    end

    //===================================================================
    //  Output drivers (open‑drain)
    //===================================================================
    assign scl_o = scl_o_drv;
    assign sda_o = sda_o_drv;

    //===================================================================
    //  Interrupt request generation
    //===================================================================
    // inta_o = IF && IEN (allow up to two clock cycles latency – synthesis will allow)
    assign inta_o = sr.IF && ctr[1];

    //===================================================================
    //  Ensure status bits are kept within the specified layout
    //===================================================================
    // SR layout already matches: {IF,TIP,3'b0,AL,BUSY,RxACK}
    // No extra logic needed; sr_next is constructed accordingly.

endmodule
