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
    //===================================================================
    // 1.  Register definitions
    //===================================================================
    // PRER – prescale register (16‑bit)
    logic [15:0] prer;
    // CTR – control register
    logic [7:0]  ctr;
    // TXR – transmit register (write only)
    logic [7:0]  txr;
    // RXR – receive register (read only)
    logic [7:0]  rxr;
    // CR – command register (write only)
    logic [7:0]  cr;
    // SR – status register (read only)
    typedef struct packed {
        logic       IF;      // bit7
        logic       TIP;     // bit6
        logic [2:0] _zero2;  // bits5:3 (reserved)
        logic       AL;      // bit2
        logic       BUSY;    // bit1
        logic       RxACK;   // bit0
    } sr_t;
    sr_t sr;

    //===================================================================
    // 2.  Bus interface (Wishbone‑like)
    //===================================================================
    // Ack generation – single cycle pulse after request is seen
    typedef enum logic [1:0] {B_IDLE, B_ACK} bus_state_t;
    bus_state_t bus_state, bus_state_nxt;
    logic request; // a new bus transaction (cyc_i && stb_i)

    assign request = cyc_i && stb_i && (bus_state == B_IDLE);

    // Read data multiplexing
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = rxr;
            3'd4:   dat_o = {sr.IF, sr.TIP, sr._zero2, sr.AL, sr.BUSY, sr.RxACK};
            default:dat_o = 8'h00;
        endcase
    end

    //===================================================================
    // 3.  Register write handling
    //===================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
            cr   <= 8'h00;
        end else begin
            if (request && we_i) begin
                unique case (adr_i)
                    3'd0:   prer[7:0]   <= dat_i;
                    3'd1:   prer[15:8]  <= dat_i;
                    3'd2:   ctr         <= dat_i;
                    3'd3:   txr         <= dat_i;
                    3'd4:   cr          <= dat_i; // command register write
                    default: ; // unused
                endcase
            end else begin
                // clear command register after it has been accepted
                if (bus_state == B_ACK && we_i && (adr_i == 3'd4))
                    cr <= 8'h00;
            end
        end
    end

    //===================================================================
    // 4.  Bus state machine (ack generation)
    //===================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            bus_state <= B_IDLE;
            ack_o     <= 1'b0;
        end else begin
            bus_state <= bus_state_nxt;
            ack_o     <= (bus_state_nxt == B_ACK);
        end
    end

    always_comb begin
        bus_state_nxt = bus_state;
        case (bus_state)
            B_IDLE: if (request) bus_state_nxt = B_ACK;
            B_ACK : bus_state_nxt = B_IDLE;
            default: bus_state_nxt = B_IDLE;
        endcase
    end

    //===================================================================
    // 5.  Control bits decoding
    //===================================================================
    // CTR bits
    logic EN, IEN;
    assign EN  = ctr[0];
    assign IEN = ctr[1];

    // CR bits
    logic IACK, ACK, WR, RD, STO, STA;
    assign IACK = cr[7];
    assign ACK  = cr[4];
    assign WR   = cr[3];
    assign RD   = cr[2];
    assign STO  = cr[1];
    assign STA  = cr[0];

    //===================================================================
    // 6.  Core clock generation (derived from PRER)
    //===================================================================
    // The internal SCL generator runs only when the core is BUSY.
    // `half_period` = PRER + 1 system clocks.
    logic [15:0] half_period;
    logic [15:0] cnt;
    logic        scl_phase; // 0 = low, 1 = high
    logic        wait_for_high; // waiting for external stretch

    assign half_period = prer + 16'd1;

    // SCL driver
    always_ff @(posedge clk) begin
        if (rst) begin
            cnt          <= 16'd0;
            scl_phase    <= 1'b1; // idle = released high
            scl_o        <= 1'b1;
            wait_for_high <= 1'b0;
        end else if (sr.BUSY) begin
            if (cnt == 16'd0) begin
                // Phase change
                if (scl_phase) begin
                    // Go to low phase – pull clock low
                    scl_phase <= 1'b0;
                    scl_o     <= 1'b0;
                    cnt       <= half_period - 1;
                end else begin
                    // Attempt to go high – release line
                    scl_o     <= 1'b1;
                    // Wait until line really goes high
                    if (scl_i) begin
                        scl_phase <= 1'b1;
                        cnt       <= half_period - 1;
                        wait_for_high <= 1'b0;
                    end else begin
                        // Clock stretching – stay low (keep scl_o=1) and wait
                        wait_for_high <= 1'b1;
                    end
                end
            end else begin
                // Count down
                cnt <= cnt - 16'd1;
                // If we are waiting for the line to rise, keep checking
                if (wait_for_high && scl_i) begin
                    // Line finally high – start high phase counting
                    scl_phase    <= 1'b1;
                    cnt          <= half_period - 1;
                    wait_for_high<= 1'b0;
                end
            end
        end else begin
            // Core idle – release both lines
            scl_o     <= 1'b1;
            scl_phase <= 1'b1;
            cnt       <= 16'd0;
            wait_for_high <= 1'b0;
        end
    end

    //===================================================================
    // 7.  Core state machine – command execution
    //===================================================================
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_TX_BIT,
        S_TX_ACK,
        S_RX_BIT,
        S_RX_ACK,
        S_STOP,
        S_WAIT_BUS // waiting for bus to become free before START
    } core_state_t;

    core_state_t state, state_nxt;

    // Shift registers and counters
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // 0..7
    logic       start_cond; // indicates start condition has been generated

    // Detect arbitration loss (we try to send '1' but line forced low)
    logic arb_lost;
    assign arb_lost = (scl_i && (sda_o == 1'b1) && (sda_i == 1'b0));

    // Detect unexpected STOP on the bus while we are busy
    logic stop_detected;
    assign stop_detected = (scl_i && sda_i && (sr.BUSY));

    // Update status register bits
    always_ff @(posedge clk) begin
        if (rst) begin
            sr.IF    <= 1'b0;
            sr.TIP   <= 1'b0;
            sr._zero2<= 3'b000;
            sr.AL    <= 1'b0;
            sr.BUSY  <= 1'b0;
            sr.RxACK <= 1'b0;
        end else begin
            // TIP is set when a command is in progress
            sr.TIP   <= (state != S_IDLE);
            // BUSY is set after a START until a STOP
            sr.BUSY  <= (state != S_IDLE);
            // IF set when command completes or arbitration lost
            if (state_nxt == S_IDLE && state != S_IDLE)
                sr.IF <= 1'b1;
            else if (IACK) // command register write clears IF
                sr.IF <= 1'b0;
            // AL set on arbitration loss, cleared by next STA
            if (arb_lost)
                sr.AL <= 1'b1;
            else if (STA && (state == S_IDLE))
                sr.AL <= 1'b0;
            // RxACK captured after TX byte
            if (state == S_TX_ACK && scl_phase && !cnt) // on ack low period
                sr.RxACK <= ~sda_i; // 0 = ACK (line low)
            // When a read byte finishes, capture RxACK for the next stop?
        end
    end

    // Interrupt generation
    always_ff @(posedge clk) begin
        if (rst)
            inta_o <= 1'b0;
        else if (IACK)
            inta_o <= 1'b0;
        else if (sr.IF && IEN)
            inta_o <= 1'b1;
        else
            inta_o <= inta_o; // retain (may be delayed up to 2 cycles)
    end

    // Core state transition
    always_comb begin
        state_nxt = state;
        // default assignments
        sda_o = 1'b1; // released unless driven later

        case (state)
            S_IDLE: begin
                // Waiting for a command
                if (EN && cr != 8'h00) begin
                    // Command ignored when EN=0 or no command bits
                    if (STA || WR || RD || STO) begin
                        // If we already own the bus, go straight to start/restart
                        if (sr.BUSY)
                            state_nxt = S_START; // repeated start
                        else
                            state_nxt = S_WAIT_BUS;
                    end
                end
            end
            S_WAIT_BUS: begin
                // Wait until the bus is idle (both lines high)
                if (scl_i && sda_i) begin
                    state_nxt = S_START;
                end
            end
            S_START: begin
                // Generate START condition: SDA falls while SCL high
                // Ensure both lines released
                if (scl_i && sda_i) begin
                    sda_o = 1'b0; // pull SDA low
                    // Keep SDA low for at least one low phase
                    if (!scl_phase) begin // we are in low phase now
                        state_nxt = (WR) ? S_TX_BIT :
                                    (RD) ? S_RX_BIT :
                                    (STO) ? S_STOP :
                                            S_IDLE;
                        // Load shift register for TX
                        if (WR) begin
                            shift_reg = txr;
                            bit_cnt   = 3'd7;
                        end
                    end
                end
            end
            S_TX_BIT: begin
                // Transmit bits, MSB first
                if (!scl_phase) begin // low phase – set SDA
                    sda_o = shift_reg[bit_cnt];
                end else if (scl_phase && cnt == 16'd0) begin // rising edge finished
                    // Sample for arbitration loss
                    if (arb_lost) begin
                        state_nxt = S_IDLE;
                    end else if (bit_cnt == 3'd0) begin
                        // Last data bit transmitted, next is ACK bit
                        state_nxt = S_TX_ACK;
                    end else begin
                        bit_cnt = bit_cnt - 3'd1;
                    end
                end
            end
            S_TX_ACK: begin
                // Release SDA for ACK from slave
                sda_o = 1'b1;
                if (scl_phase && cnt == 16'd0) begin
                    // Capture ACK level
                    sr.RxACK <= ~sda_i; // 0 = ACK (low)
                    // After ACK, either STOP or wait for next command
                    if (STO)
                        state_nxt = S_STOP;
                    else
                        state_nxt = S_IDLE;
                end
            end
            S_RX_BIT: begin
                // Receive bits – release SDA during low phase
                sda_o = 1'b1;
                if (scl_phase && cnt == 16'd0) begin
                    // Sample data bit on SCL high
                    shift_reg[bit_cnt] = sda_i;
                    if (bit_cnt == 3'd0) begin
                        // All 8 bits received
                        rxr = shift_reg;
                        state_nxt = S_RX_ACK;
                    end else begin
                        bit_cnt = bit_cnt - 3'd1;
                    end
                end
            end
            S_RX_ACK: begin
                // Send ACK/NACK according to CR.ACK
                if (!scl_phase) begin // low phase – drive SDA
                    sda_o = (ACK) ? 1'b1 : 1'b0; // ACK=1 -> NACK (release), ACK=0 -> ACK (pull low)
                end else if (scl_phase && cnt == 16'd0) begin
                    // After ACK bit, generate STOP if requested
                    if (STO)
                        state_nxt = S_STOP;
                    else
                        state_nxt = S_IDLE;
                end
            end
            S_STOP: begin
                // Generate STOP: SDA rises while SCL high
                if (!scl_phase) begin
                    // Ensure SDA low before STOP
                    sda_o = 1'b0;
                end else if (scl_i && sda_i) begin
                    // Both lines high – STOP completed
                    state_nxt = S_IDLE;
                end else begin
                    // Release SDA while SCL high to create STOP
                    sda_o = 1'b1;
                end
            end
            default: state_nxt = S_IDLE;
        endcase

        // Arbitration loss or unexpected STOP aborts command
        if (arb_lost || stop_detected) begin
            state_nxt = S_IDLE;
            sr.AL    = 1'b1;
            sr.IF    = 1'b1;
        end
    end

    // Sequential state register
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
        end else begin
            state <= state_nxt;
        end
    end

    //===================================================================
    // 8.  Final line drivers (open‑drain)
    //===================================================================
    // sda_o and scl_o are already driven in the state machine and
    // clock generator; they stay released (logic 1) when not actively pulling low.
    //===================================================================

endmodule
