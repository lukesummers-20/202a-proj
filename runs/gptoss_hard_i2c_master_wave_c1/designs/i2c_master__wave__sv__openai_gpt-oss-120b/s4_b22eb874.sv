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
    // PRER: 16‑bit prescale (reset = 0xFFFF)
    logic [15:0] prer;
    // CTR register (reset = 0x00)
    logic [7:0]  ctr;
    // TXR / RXR registers
    logic [7:0]  txr;
    logic [7:0]  rxr;
    // Command register (write‑only)
    logic [7:0]  cr;
    // Status register (read‑only)
    typedef struct packed {
        logic IF;      // bit7
        logic TIP;     // bit6
        logic [2:0] _z; // bits5‑3 are zero
        logic AL;      // bit2
        logic BUSY;    // bit1
        logic RxACK;   // bit0
    } sr_t;
    sr_t sr;

    // --------------------------------------------------------------------
    // Bus interface (Wishbone‑like)
    // --------------------------------------------------------------------
    // internal combinatorial data for reads
    logic [7:0] bus_rdata;
    logic       bus_req;
    logic       bus_ack;

    assign bus_req = cyc_i && stb_i && !ack_o; // request seen this cycle
    assign bus_ack = bus_req;                  // we always ACK in the next cycle

    // --------------------------------------------------------------------
    // Control signals extracted from registers
    // --------------------------------------------------------------------
    logic en, ien;          // CTR[0] EN, CTR[1] IEN
    assign en  = ctr[0];
    assign ien = ctr[1];

    // Command bits (latched when a new command is written)
    logic cmd_iack, cmd_ack, cmd_wr, cmd_rd, cmd_sto, cmd_sta;
    // --------------------------------------------------------------------
    // State machine for I2C bus handling
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_BIT_LOW,
        S_BIT_HIGH,
        S_ACK_LOW,
        S_ACK_HIGH,
        S_STOP_LOW,
        S_STOP_HIGH,
        S_DONE
    } fsm_state_t;

    fsm_state_t state, nxt_state;

    // Bit counter (0‑7)
    logic [2:0] bit_cnt;
    // Bit being transmitted (for WR) or received (for RD)
    logic       tx_bit;
    // Capture of slave ACK/NACK after a transmitted byte
    logic       slave_ack; // 0 = ACK, 1 = NACK (stored as RxACK)

    // --------------------------------------------------------------------
    // Clock divider for SCL generation (P = PRER+1)
    // --------------------------------------------------------------------
    logic [15:0] div_cnt;
    logic        scl_int;      // internal SCL toggle (0 = low, 1 = high)
    logic        scl_int_r;    // registered version for edge detection

    always_ff @(posedge clk) begin
        if (rst) begin
            div_cnt   <= 16'd0;
            scl_int   <= 1'b1; // idle state = high
        end else if (en) begin
            if (div_cnt == prer) begin
                div_cnt <= 16'd0;
                scl_int <= ~scl_int;
            end else begin
                div_cnt <= div_cnt + 16'd1;
            end
        end else begin
            // when core disabled keep bus released
            div_cnt <= 16'd0;
            scl_int <= 1'b1;
        end
    end

    // edge detection
    always_ff @(posedge clk) scl_int_r <= scl_int;
    wire scl_rising  = ( scl_int && !scl_int_r );
    wire scl_falling = ( !scl_int && scl_int_r );

    // --------------------------------------------------------------------
    // Output driver for open‑drain lines
    // --------------------------------------------------------------------
    // scl_o follows internal generation (0 = drive low, 1 = release)
    assign scl_o = scl_int ? 1'b1 : 1'b0;
    // sda_o is driven by the FSM; default release
    logic sda_o_reg;
    assign sda_o = sda_o_reg;

    // --------------------------------------------------------------------
    // Bus read data
    // --------------------------------------------------------------------
    always_comb begin
        unique case (adr_i)
            3'd0:   bus_rdata = prer[7:0];
            3'd1:   bus_rdata = prer[15:8];
            3'd2:   bus_rdata = ctr;
            3'd3:   bus_rdata = rxr;
            3'd4:   bus_rdata = {sr.IF, sr.TIP, sr._z, sr.AL, sr.BUSY, sr.RxACK};
            default: bus_rdata = 8'h00;
        endcase
    end

    // --------------------------------------------------------------------
    // Wishbone‑like bus handling (single‑cycle ACK)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            // reset registers
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            cr      <= 8'h00;
            sr      <= '{default:0};
        end else begin
            // default
            ack_o <= 1'b0;
            // bus request handling
            if (bus_req) begin
                ack_o <= 1'b1;
                if (we_i) begin
                    // WRITE
                    unique case (adr_i)
                        3'd0:   prer[7:0]   <= dat_i;
                        3'd1:   prer[15:8]  <= dat_i;
                        3'd2:   ctr        <= dat_i;
                        3'd3:   txr        <= dat_i;
                        3'd4:   begin
                                    cr <= dat_i;
                                    // latch command bits immediately (used by FSM)
                                    cmd_iack <= dat_i[7];
                                    cmd_ack   <= dat_i[4];
                                    cmd_wr    <= dat_i[3];
                                    cmd_rd    <= dat_i[2];
                                    cmd_sto   <= dat_i[1];
                                    cmd_sta   <= dat_i[0];
                                    // IACK clears interrupt flag
                                    if (dat_i[7]) sr.IF <= 1'b0;
                                end
                        default: ;
                    endcase
                end else begin
                    // READ
                    dat_o <= bus_rdata;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output (inta_o = IF && IEN, with up to 2‑cycle latency)
    // --------------------------------------------------------------------
    logic inta_q;
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_q <= 1'b0;
        end else begin
            // simple 2‑cycle synchroniser
            inta_q <= sr.IF && ien;
        end
    end
    assign inta_o = inta_q;

    // --------------------------------------------------------------------
    // I2C command state machine
    // --------------------------------------------------------------------
    // command start condition
    logic start_command;
    assign start_command = (cr[0] || cr[3] || cr[2]) && en && !sr.BUSY; // any command while enabled

    // FSM next‑state logic
    always_comb begin
        nxt_state = state;
        case (state)
            S_IDLE: begin
                if (start_command) begin
                    nxt_state = cmd_sta ? S_START : S_BIT_LOW;
                end
            end
            S_START: begin
                // after START condition we begin first data bit
                nxt_state = S_BIT_LOW;
            end
            S_BIT_LOW: begin
                if (scl_falling) nxt_state = S_BIT_HIGH;
            end
            S_BIT_HIGH: begin
                if (scl_rising) begin
                    // after high phase examine arbitration or capture
                    if (cmd_wr && !tx_bit && (sda_i == 1'b0) && (sda_o_reg == 1'b1)) begin
                        // arbitration lost (we tried to release a '1' but line is low)
                        nxt_state = S_DONE;
                    end else if ( bit_cnt == 3'd7 ) begin
                        // last data bit handled
                        nxt_state = (cmd_wr) ? S_ACK_LOW :
                                    (cmd_rd) ? S_BIT_LOW : S_DONE;
                    end else begin
                        nxt_state = S_BIT_LOW;
                    end
                end
            end
            S_ACK_LOW: begin
                if (scl_falling) nxt_state = S_ACK_HIGH;
            end
            S_ACK_HIGH: begin
                if (scl_rising) nxt_state = (cmd_sto) ? S_STOP_LOW : S_DONE;
            end
            S_STOP_LOW: begin
                if (scl_falling) nxt_state = S_STOP_HIGH;
            end
            S_STOP_HIGH: begin
                if (scl_rising) nxt_state = S_DONE;
            end
            S_DONE: begin
                nxt_state = S_IDLE;
            end
            default: nxt_state = S_IDLE;
        endcase
    end

    // FSM sequential block
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            bit_cnt      <= 3'd0;
            sda_o_reg    <= 1'b1; // release
            sr           <= '{default:0};
            slave_ack    <= 1'b0;
            tx_bit       <= 1'b0;
        end else begin
            state <= nxt_state;
            // default line release
            sda_o_reg <= 1'b1;
            // state actions
            case (state)
                S_IDLE: begin
                    if (start_command) begin
                        // capture command bits on entry
                        // generate BUSY and TIP flags
                        sr.BUSY <= 1'b1;
                        sr.TIP  <= 1'b1;
                        // reset counters
                        bit_cnt <= 3'd0;
                    end
                end
                S_START: begin
                    // generate START condition: while SCL high, pull SDA low
                    sda_o_reg <= 1'b0; // pull low
                end
                S_BIT_LOW: begin
                    // drive SCL low (already via scl_o)
                    // set SDA for the bit (WR) or release for RD
                    if (cmd_wr) begin
                        tx_bit   <= txr[7 - bit_cnt];
                        sda_o_reg <= txr[7 - bit_cnt] ? 1'b1 : 1'b0;
                    end else if (cmd_rd) begin
                        // release line for slave to drive
                        sda_o_reg <= 1'b1;
                    end
                end
                S_BIT_HIGH: begin
                    // SCL high, sample or check arbitration
                    if (cmd_wr) begin
                        // arbitration check already performed in next_state logic
                        ;
                    end else if (cmd_rd) begin
                        // shift in received bit
                        rxr[7 - bit_cnt] <= sda_i;
                    end
                end
                S_ACK_LOW: begin
                    // release SDA for ACK bit from slave
                    sda_o_reg <= 1'b1;
                end
                S_ACK_HIGH: begin
                    // sample ACK from slave
                    slave_ack <= sda_i; // 0 = ACK, 1 = NACK
                    sr.RxACK <= sda_i;
                    // clear TXR after transmission
                    txr <= 8'h00;
                end
                S_STOP_LOW: begin
                    // generate STOP: ensure SDA low while SCL low
                    sda_o_reg <= 1'b0;
                end
                S_STOP_HIGH: begin
                    // release SCL (already) and then release SDA for STOP
                    sda_o_reg <= 1'b1;
                end
                S_DONE: begin
                    // command finished
                    sr.IF   <= 1'b1;
                    sr.TIP  <= 1'b0;
                    sr.BUSY <= 1'b0;
                    // AL is set only on arbitration loss; cleared on next STA
                    if (sr.AL && !cmd_sta) sr.AL <= 1'b1; // hold
                    else if (cmd_sta) sr.AL <= 1'b0;
                end
                default: ;
            endcase

            // bit counter management
            if (state == S_BIT_HIGH && scl_rising) begin
                if (bit_cnt < 3'd7) bit_cnt <= bit_cnt + 3'd1;
            end
            // after ACK, reset bit counter for next byte if needed
            if (state == S_ACK_HIGH && !cmd_sto) begin
                bit_cnt <= 3'd0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Arbitration loss detection (any time during a write when we try to send '1')
    // --------------------------------------------------------------------
    // Simple detection: if we are in S_BIT_HIGH, we intended a '1', and sda_i==0
    // then set AL and abort the command.
    always_ff @(posedge clk) begin
        if (rst) begin
            sr.AL <= 1'b0;
        end else if (state == S_BIT_HIGH && scl_rising && cmd_wr && tx_bit && (sda_i == 1'b0)) begin
            // arbitration lost
            sr.AL   <= 1'b1;
            sr.IF   <= 1'b1;
            sr.TIP  <= 1'b0;
            sr.BUSY <= 1'b0;
        end
    end

endmodule
