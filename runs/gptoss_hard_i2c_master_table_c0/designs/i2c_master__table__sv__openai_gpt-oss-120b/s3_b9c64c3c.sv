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
    // Register definitions
    // ------------------------------------------------------------
    logic [15:0] prer;          // prescaler (PRER)
    logic [7:0]  ctr;           // control register (CTR)
    logic [7:0]  txr;           // transmit register (TXR)
    logic [7:0]  rxr;           // receive register (RXR)
    logic [7:0]  cr;            // command register (CR, write‑only)
    logic [7:0]  sr;            // status register (SR, read‑only)

    // Reset values
    localparam [15:0] PRER_RESET = 16'h00FF;
    localparam [7:0]  CTR_RESET  = 8'h00;
    localparam [7:0]  SR_RESET   = 8'h00;

    // ------------------------------------------------------------
    // Bus interface (simple Wishbone‑like handshake)
    // ------------------------------------------------------------
    // one‑cycle acknowledge
    logic bus_req;
    logic ack_reg;

    assign ack_o = ack_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            bus_req <= 1'b0;
            ack_reg <= 1'b0;
        end else begin
            // request when a cycle/strobe is present and we have not yet acked
            bus_req <= cyc_i && stb_i && !ack_reg;
            ack_reg <= bus_req;          // generate ack for exactly one cycle
        end
    end

    // ------------------------------------------------------------
    // Register read/write handling
    // ------------------------------------------------------------
    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= PRER_RESET;
            ctr  <= CTR_RESET;
            txr  <= 8'h00;
            cr   <= 8'h00;
        end else if (bus_req && we_i) begin
            unique case (adr_i)
                3'd0: prer[7:0]   <= dat_i;          // PRER low byte
                3'd1: prer[15:8]  <= dat_i;          // PRER high byte
                3'd2: ctr         <= dat_i;          // CTR
                3'd3: txr         <= dat_i;          // TXR
                3'd4: cr          <= dat_i;          // CR (command)
                default: ; // unused addresses
            endcase
        end
    end

    // read side
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = rxr;          // read receives data
            3'd4:   dat_o = sr;           // status register
            default: dat_o = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // Interrupt handling
    // ------------------------------------------------------------
    assign inta_o = sr[0] && ctr[6];   // IF && IEN

    // ------------------------------------------------------------
    // I2C clock generation (open‑drain)
    // ------------------------------------------------------------
    // prescaler period P = prer + 1
    logic [15:0] clk_cnt;
    logic        scl_int;              // internal SCL state, 1 = high, 0 = low

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt <= 16'd0;
            scl_int <= 1'b1;          // bus idle high
        end else begin
            if (clk_cnt == 16'd0) begin
                scl_int <= ~scl_int;
                clk_cnt <= prer;      // reload with half‑period count
            end else begin
                clk_cnt <= clk_cnt - 1'b1;
            end
        end
    end

    // drive open‑drain clock line
    assign scl_o = scl_int ? 1'b1 : 1'b0;   // release when high, pull low when low

    // ------------------------------------------------------------
    // Command state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_WR_BIT,
        S_WR_ACK,
        S_RD_BIT,
        S_RD_ACK,
        S_STOP,
        S_DONE
    } state_t;

    state_t      cur_state, nxt_state;
    logic [2:0]  bit_cnt;               // counts bits 0‑7
    logic        rx_ack_bit;           // captured ACK after a write
    logic        arbitration_lost;       // flag for arbitration loss detection
    logic        bus_busy;             // BUSY flag (external detection)

    // previous values for edge detection
    logic prev_sda_i, prev_scl_i;

    // capture previous bus samples
    always_ff @(posedge clk) begin
        if (rst) begin
            prev_sda_i <= 1'b1;
            prev_scl_i <= 1'b1;
        end else begin
            prev_sda_i <= sda_i;
            prev_scl_i <= scl_i;
        end
    end

    // detect external START (falling SDA while SCL high) – sets BUSY
    wire start_detected = (prev_sda_i == 1'b1) && (sda_i == 1'b0) && scl_i;
    // detect external STOP (rising SDA while SCL high) – clears BUSY
    wire stop_detected  = (prev_sda_i == 1'b0) && (sda_i == 1'b1) && scl_i;

    // arbitration loss detection (core releases SDA but sees SDA low while SCL high)
    wire arb_lost = (sda_o == 1'b1) && (sda_i == 1'b0) && scl_i && (sr[1] == 1'b1); // TIP asserted

    // ------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------
    always_comb begin
        nxt_state = cur_state;
        case (cur_state)
            S_IDLE: begin
                if (cr[7] || cr[6] || cr[5] || cr[4]) begin // STA, STO, RD, WR
                    if (ctr[7])                     // EN = 1
                        nxt_state = S_START;
                end
            end
            S_START: begin
                // after one SCL high period we move to the appropriate next state
                if (scl_int) begin
                    if (cr[5])               // WR
                        nxt_state = S_WR_BIT;
                    else if (cr[4])          // RD
                        nxt_state = S_RD_BIT;
                    else if (cr[6])          // STO without data transfer
                        nxt_state = S_STOP;
                    else
                        nxt_state = S_DONE; // nothing to do
                end
            end
            // Write sequence: send 8 bits, then ACK capture
            S_WR_BIT: begin
                if (scl_int && (bit_cnt == 3'd7) && (clk_cnt == 16'd0))
                    nxt_state = S_WR_ACK;
            end
            S_WR_ACK: begin
                if (scl_int && (clk_cnt == 16'd0))
                    nxt_state = (cr[6]) ? S_STOP : S_DONE;
            end
            // Read sequence: receive 8 bits, then send ACK/NACK
            S_RD_BIT: begin
                if (scl_int && (bit_cnt == 3'd7) && (clk_cnt == 16'd0))
                    nxt_state = S_RD_ACK;
            end
            S_RD_ACK: begin
                if (scl_int && (clk_cnt == 16'd0))
                    nxt_state = (cr[6]) ? S_STOP : S_DONE;
            end
            S_STOP: begin
                if (scl_int && (clk_cnt == 16'd0))
                    nxt_state = S_DONE;
            end
            S_DONE: begin
                nxt_state = S_IDLE;
            end
            default: nxt_state = S_IDLE;
        endcase
        // arbitration loss forces immediate return to IDLE
        if (arb_lost)
            nxt_state = S_IDLE;
    end

    // ------------------------------------------------------------
    // Sequential state update and actions
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_state       <= S_IDLE;
            bit_cnt         <= 3'd0;
            rx_ack_bit      <= 1'b0;
            rxr             <= 8'h00;
            sr              <= SR_RESET;
            arbitration_lost<= 1'b0;
            bus_busy        <= 1'b0;
            sda_o           <= 1'b1; // released
        end else begin
            // update BUSY from external bus activity
            if (start_detected)  bus_busy <= 1'b1;
            if (stop_detected)   bus_busy <= 1'b0;

            // capture arbitration loss
            if (arb_lost) begin
                arbitration_lost <= 1'b1;
                sr[5]            <= 1'b1; // AL
                sr[0]            <= 1'b1; // IF
                sr[1]            <= 1'b0; // TIP cleared
            end

            // normal FSM processing
            cur_state <= nxt_state;

            case (cur_state)
                S_IDLE: begin
                    // clear flags when idle (except those that persist)
                    if (!arbitration_lost) begin
                        sr[0] <= 1'b0; // IF cleared by IACK later
                        sr[1] <= 1'b0; // TIP
                    end
                    sda_o <= 1'b1; // release data line
                    bit_cnt <= 3'd0;
                end
                S_START: begin
                    // generate START condition: SDA falls while SCL high
                    if (!scl_int) begin
                        // ensure SCL is high before pulling SDA low
                        sda_o <= 1'b1;
                    end else begin
                        sda_o <= 1'b0; // pull low to start
                        // after one half‑period we will release in next state
                    end
                    sr[6] <= 1'b1; // BUSY asserted
                    sr[1] <= 1'b1; // TIP asserted
                end
                S_WR_BIT: begin
                    // drive data bits MSB first
                    if (!scl_int) begin // during low phase, set data
                        sda_o <= txr[7 - bit_cnt];
                    end
                    // count bits on rising edge of SCL
                    if (scl_int && (clk_cnt == 16'd0)) begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                S_WR_ACK: begin
                    // release SDA for ACK from slave
                    sda_o <= 1'b1;
                    // sample ACK on the 9th high phase
                    if (scl_int && (clk_cnt == 16'd0)) begin
                        rx_ack_bit <= ~sda_i; // 0 = ACK, capture as 1 when ACKed
                        sr[7] <= ~sda_i;      // RxACK (0 = acknowledged)
                        bit_cnt <= 3'd0;
                    end
                end
                S_RD_BIT: begin
                    // release SDA for slave to drive
                    sda_o <= 1'b1;
                    // sample data on SCL high
                    if (scl_int && (clk_cnt == 16'd0)) begin
                        rxr[7 - bit_cnt] <= sda_i;
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                S_RD_ACK: begin
                    // drive ACK/NACK according to CR[3] (ACK bit)
                    if (!scl_int) begin
                        sda_o <= cr[3] ? 1'b1 : 1'b0; // ACK=0 -> pull low, NACK=1 -> release
                    end
                    // after ninth high phase, release line
                    if (scl_int && (clk_cnt == 16'd0)) begin
                        sda_o <= 1'b1;
                        bit_cnt <= 3'd0;
                    end
                end
                S_STOP: begin
                    // generate STOP: SDA rises while SCL high
                    if (!scl_int) begin
                        sda_o <= 1'b0; // ensure SDA low before STOP
                    end else begin
                        sda_o <= 1'b1; // release to create rising edge
                    end
                    sr[6] <= 1'b0; // BUSY cleared (will also be cleared by external STOP)
                end
                S_DONE: begin
                    // command finished
                    sr[0] <= 1'b1; // IF set
                    sr[1] <= 1'b0; // TIP cleared
                    // clear AL on a new command with STA
                    if (cr[7])
                        sr[5] <= 1'b0;
                    // clear command register (except IACK)
                    cr[0] <= 1'b0; // IACK cleared after being acted upon
                end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // IACK handling (clear IF)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // nothing
        end else if (bus_req && we_i && (adr_i == 3'd4) && (dat_i[0] == 1'b1)) begin
            sr[0] <= 1'b0; // clear IF
        end
    end

endmodule
