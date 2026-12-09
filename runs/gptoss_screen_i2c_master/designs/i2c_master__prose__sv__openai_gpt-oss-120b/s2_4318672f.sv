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
    logic [7:0] prer_low, prer_high;      // prescale low / high byte
    logic [7:0] ctr_reg;                  // control register
    logic [7:0] txr_reg;                  // transmit register
    logic [7:0] rxr_reg;                  // receive register (read‑only)
    logic [7:0] sr_reg;                   // status register (read‑only)

    // reset values
    localparam [7:0] CTR_RST = 8'h00;
    localparam [7:0] SR_RST  = 8'h00;

    // status bits positions
    localparam int BIT_RXACK = 7;
    localparam int BIT_BUSY  = 6;
    localparam int BIT_AL    = 5;
    localparam int BIT_TIP   = 1;
    localparam int BIT_IF    = 0;

    // control bits
    localparam int EN_BIT   = 7;
    localparam int IEN_BIT  = 6;

    // command bits
    localparam int STA_BIT  = 7;
    localparam int STO_BIT  = 6;
    localparam int RD_BIT   = 5;
    localparam int WR_BIT   = 4;
    localparam int ACK_BIT  = 3;
    localparam int IACK_BIT = 0;

    // ------------------------------------------------------------
    // Bus interface (ack generation)
    // ------------------------------------------------------------
    logic bus_req;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o   <= 1'b0;
            bus_req <= 1'b0;
        end else begin
            if (bus_req) begin
                ack_o   <= 1'b1;      // one‑cycle acknowledge
                bus_req <= 1'b0;
            end else if (cyc_i && stb_i) begin
                bus_req <= 1'b1;
                ack_o   <= 1'b0;
            end else begin
                ack_o <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Read data multiplexer
    // ------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        case (adr_i)
            3'd0: dat_o = prer_low;
            3'd1: dat_o = prer_high;
            3'd2: dat_o = ctr_reg;
            3'd3: dat_o = rxr_reg;          // read RXR
            3'd4: dat_o = sr_reg;           // read SR
            default: dat_o = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // Register write handling (performed when ack_o is asserted)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_low <= 8'hFF;
            prer_high<= 8'hFF;
            ctr_reg  <= CTR_RST;
            txr_reg  <= 8'h00;
            // sr_reg will be cleared later
        end else if (ack_o && cyc_i && stb_i && we_i) begin
            case (adr_i)
                3'd0: prer_low  <= dat_i;
                3'd1: prer_high <= dat_i;
                3'd2: ctr_reg   <= dat_i & 8'hC0;   // only EN and IEN are writable
                3'd3: txr_reg   <= dat_i;          // write TXR
                // address 4 (CR) handled separately
                default: ; // no action
            endcase
        end
    end

    // ------------------------------------------------------------
    // Prescaler / SCL generator (simple clock divider)
    // ------------------------------------------------------------
    logic [15:0] prer;          // full 16‑bit prescale value
    assign prer = {prer_high, prer_low};

    // P = prer + 1   (minimum 4 because host guarantees prer >= 3)
    logic [15:0] p_val;
    assign p_val = prer + 1'b1;

    // Counter to create internal SCL phases (low/high)
    logic [$clog2(65536)-1:0] clk_cnt;
    logic                     scl_int; // 0 = low, 1 = high
    always_ff @(posedge clk) begin
        if (rst || !ctr_reg[EN_BIT]) begin
            clk_cnt <= '0;
            scl_int <= 1'b0;
        end else begin
            if (clk_cnt == p_val - 1) begin
                clk_cnt <= '0;
                scl_int <= ~scl_int;
            end else begin
                clk_cnt <= clk_cnt + 1'b1;
            end
        end
    end

    // Edge detection for internal SCL
    logic scl_int_d;
    always_ff @(posedge clk) scl_int_d <= scl_int;
    wire scl_rising =  scl_int && !scl_int_d;
    wire scl_falling = !scl_int &&  scl_int_d;

    // ------------------------------------------------------------
    // State machine for I2C command execution
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_WR_BIT,
        S_WR_ACK,
        S_RD_BIT,
        S_RD_ACK,
        S_STOP,
        S_ABORT
    } state_t;

    state_t   cur_state, nxt_state;
    logic [2:0] bit_cnt;         // counts 7..0 (3 bits enough)
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;

    // Command registers (latched on write to CR)
    logic       cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic       cmd_pending;
    logic       iack_set;
    // Status flags
    logic       tip_reg;   // TIP
    logic       busy_reg;  // BUSY
    logic       al_reg;    // Arbitration lost
    logic       if_reg;    // IF (interrupt flag)
    logic       rxack_reg; // RxACK result of last write

    // Capture command on write to CR (when ack_o asserts)
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_pending <= 1'b0;
            iack_set    <= 1'b0;
            cmd_sta     <= 1'b0;
            cmd_sto     <= 1'b0;
            cmd_rd      <= 1'b0;
            cmd_wr      <= 1'b0;
            cmd_ack     <= 1'b0;
        end else if (ack_o && cyc_i && stb_i && we_i && (adr_i == 3'd4)) begin
            // store command bits
            cmd_sta     <= dat_i[STA_BIT];
            cmd_sto     <= dat_i[STO_BIT];
            cmd_rd      <= dat_i[RD_BIT];
            cmd_wr      <= dat_i[WR_BIT];
            cmd_ack     <= dat_i[ACK_BIT];
            iack_set    <= dat_i[IACK_BIT];
            // command is considered pending only if EN is set and at least one
            // of STA/WR/RD/STO is asserted.
            cmd_pending <= ctr_reg[EN_BIT] && (|dat_i[7:1]);
        end else begin
            // clear pending after it has been taken
            if (cur_state != S_IDLE) cmd_pending <= 1'b0;
            iack_set <= 1'b0;
        end
    end

    // ----------------------------------------------------------------
    // Arbitration loss detection (simple version)
    // ----------------------------------------------------------------
    wire arb_lost = scl_int && sda_o && !sda_i; // we tried to release SDA while line is low

    // ----------------------------------------------------------------
    // Next‑state combinatorial logic
    // ----------------------------------------------------------------
    always_comb begin
        nxt_state = cur_state;
        case (cur_state)
            S_IDLE: begin
                if (cmd_pending) begin
                    nxt_state = cmd_sta ? S_START :
                                cmd_wr   ? S_WR_BIT :
                                cmd_rd   ? S_RD_BIT :
                                cmd_sto  ? S_STOP  :
                                S_IDLE;
                end
            end
            S_START: begin
                // after we have seen a rising edge on internal SCL with SDA low,
                // we consider the start condition complete
                if (scl_rising) nxt_state = (cmd_wr) ? S_WR_BIT :
                                          (cmd_rd) ? S_RD_BIT :
                                          (cmd_sto)? S_STOP :
                                          S_IDLE;
            end
            S_WR_BIT: begin
                if (scl_rising) begin
                    if (bit_cnt == 3'd0) nxt_state = S_WR_ACK;
                end
            end
            S_WR_ACK: begin
                if (scl_rising) nxt_state = (cmd_sto) ? S_STOP : S_IDLE;
            end
            S_RD_BIT: begin
                if (scl_rising) begin
                    if (bit_cnt == 3'd0) nxt_state = S_RD_ACK;
                end
            end
            S_RD_ACK: begin
                if (scl_rising) nxt_state = (cmd_sto) ? S_STOP : S_IDLE;
            end
            S_STOP: begin
                // STOP is completed once we have seen a rising edge while SDA is released
                if (scl_rising) nxt_state = S_IDLE;
            end
            S_ABORT: begin
                nxt_state = S_IDLE;
            end
            default: nxt_state = S_IDLE;
        endcase

        // arbitration loss forces abort
        if (arb_lost) nxt_state = S_ABORT;
    end

    // ----------------------------------------------------------------
    // Sequential state update and output generation
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_state   <= S_IDLE;
            bit_cnt     <= 3'd0;
            tx_shift    <= 8'h00;
            rx_shift    <= 8'h00;
            // status registers
            tip_reg     <= 1'b0;
            busy_reg    <= 1'b0;
            al_reg      <= 1'b0;
            if_reg      <= 1'b0;
            rxack_reg   <= 1'b0;
            // I2C line drivers
            scl_o       <= 1'b1; // released
            sda_o       <= 1'b1; // released
            // other regs
            sr_reg      <= SR_RST;
            rxr_reg     <= 8'h00;
        end else begin
            cur_state <= nxt_state;

            // default line drivers (released)
            scl_o <= 1'b1;
            sda_o <= 1'b1;

            // ---- STATUS flags ----
            // TIP handling
            if (cur_state == S_IDLE && nxt_state != S_IDLE) begin
                // entering command
                tip_reg <= cmd_wr || cmd_rd;
            end else if (cur_state == S_WR_ACK || cur_state == S_RD_ACK) begin
                // command completed (no STO)
                tip_reg <= 1'b0;
                if_reg  <= 1'b1; // set IF on completion
            end else if (cur_state == S_STOP && scl_rising) begin
                // after STOP, command fully finished
                tip_reg <= 1'b0;
                if_reg  <= 1'b1;
            end else if (arb_lost) begin
                tip_reg <= 1'b0;
                if_reg  <= 1'b1;
            end

            // BUSY handling
            if (cur_state == S_START && scl_rising) begin
                busy_reg <= 1'b1; // start condition seen
            end else if (cur_state == S_STOP && scl_rising) begin
                busy_reg <= 1'b0; // stop condition seen
            end

            // AL handling
            if (arb_lost) begin
                al_reg <= 1'b1;
            end else if (cmd_sta && cur_state == S_IDLE && nxt_state != S_IDLE) begin
                al_reg <= 1'b0; // cleared by a new START
            end

            // IF clear by IACK in CR write
            if (iack_set) if_reg <= 1'b0;

            // ---- Transmission logic ----
            case (cur_state)
                S_IDLE: begin
                    if (cmd_pending) begin
                        // latch data for transmission
                        tx_shift <= txr_reg;
                        rx_shift <= 8'h00;
                        bit_cnt  <= 3'd7;
                    end
                end
                S_START: begin
                    // generate START condition: SDA low while SCL high
                    sda_o <= 1'b0; // pull SDA low
                    scl_o <= 1'b1; // release SCL (must already be high)
                end
                S_WR_BIT: begin
                    // drive data during low phase
                    if (scl_int == 1'b0) begin
                        // set SDA according to current bit
                        sda_o <= tx_shift[bit_cnt];
                    end
                    if (scl_rising) begin
                        if (bit_cnt != 3'd0) bit_cnt <= bit_cnt - 1'b1;
                    end
                end
                S_WR_ACK: begin
                    // release SDA for ACK bit
                    sda_o <= 1'b1; // release
                    if (scl_rising) begin
                        rxack_reg <= ~sda_i; // 0 = ACK from slave
                        sr_reg[BIT_RXACK] <= ~sda_i;
                        // store ACK result, keep SR bits updated later
                    end
                end
                S_RD_BIT: begin
                    // release SDA to let slave drive
                    sda_o <= 1'b1;
                    if (scl_rising) begin
                        rx_shift[bit_cnt] <= sda_i;
                        if (bit_cnt != 3'd0) bit_cnt <= bit_cnt - 1'b1;
                    end
                end
                S_RD_ACK: begin
                    // generate ACK/NACK from master according to cmd_ack
                    if (scl_int == 1'b0) begin
                        sda_o <= (cmd_ack) ? 1'b1 : 1'b0; // NACK if cmd_ack=1
                    end
                    if (scl_rising) begin
                        rxr_reg <= rx_shift; // capture received byte
                    end
                end
                S_STOP: begin
                    // generate STOP: release SDA while SCL high
                    // ensure SDA low first (if not already)
                    if (scl_int == 1'b0) begin
                        sda_o <= 1'b0; // pull low during low phase
                    end else begin
                        sda_o <= 1'b1; // release during high phase -> STOP edge
                    end
                end
                S_ABORT: begin
                    // release both lines immediately
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
                default: ;
            endcase

            // ---- Status register assembly ----
            sr_reg[BIT_BUSY] <= busy_reg;
            sr_reg[BIT_AL]   <= al_reg;
            sr_reg[BIT_TIP]  <= tip_reg;
            sr_reg[BIT_IF]   <= if_reg;
            // RxACK already updated in S_WR_ACK
        end
    end

    // ------------------------------------------------------------
    // Interrupt output (may be delayed up to two cycles – simple direct)
    // ------------------------------------------------------------
    assign inta_o = sr_reg[BIT_IF] && ctr_reg[IEN_BIT];

endmodule
