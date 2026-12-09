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
    // PRER : prescale register (reset 0xFFFF)
    logic [15:0] prer;
    // CTR : control register (reset 0x00)
    logic [7:0]  ctr;
    // TXR / RXR
    logic [7:0]  txr;
    logic [7:0]  rxr;
    // SR bits (read‑only)
    logic        sr_rxack;
    logic        sr_busy;
    logic        sr_al;
    logic        sr_tip;
    logic        sr_if;

    // ------------------------------------------------------------
    // Register decode & bus interface
    // ------------------------------------------------------------
    // combinational read data
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = rxr;
            3'd4:   dat_o = {sr_rxack, sr_busy, sr_al, 1'b0, sr_tip, 1'b0, sr_if};
            default:dat_o = 8'h00;
        endcase
    end

    // acknowledge generation (single cycle)
    logic ack_req;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_req <= 1'b0;
        end else begin
            ack_req <= (cyc_i && stb_i && !ack_req);
        end
    end
    assign ack_o = ack_req;

    // write side – synchronous
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
            // status bits cleared
            sr_rxack <= 1'b0;
            sr_busy  <= 1'b0;
            sr_al    <= 1'b0;
            sr_tip   <= 1'b0;
            sr_if    <= 1'b0;
        end else if (cyc_i && stb_i && we_i && ack_req) begin
            unique case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: ctr         <= dat_i & 8'hC0; // only EN and IEN writeable
                3'd3: txr         <= dat_i;
                3'd4: begin
                          // handle IACK first
                          if (dat_i[0]) sr_if <= 1'b0;
                          // command register
                          if (dat_i[7:0] != 8'h00) begin
                              // command is latched only when EN is set and no command in progress
                              if (ctr[7] && !sr_tip) begin
                                  // start new command
                                  cmd_reg <= dat_i;
                                  sr_tip  <= 1'b1;   // TIP asserted
                              end
                          end
                      end
                default: ; // unused
            endcase
        end
    end

    // ------------------------------------------------------------
    // Command handling
    // ------------------------------------------------------------
    // latch command bits
    logic [7:0] cmd_reg;
    logic       cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    always_comb begin
        cmd_sta = cmd_reg[7];
        cmd_sto = cmd_reg[6];
        cmd_rd  = cmd_reg[5];
        cmd_wr  = cmd_reg[4];
        cmd_ack = cmd_reg[3];
        // other bits ignored
    end

    // ------------------------------------------------------------
    // I2C clock generator (prescale based)
    // ------------------------------------------------------------
    logic [15:0] prescale_cnt;
    logic        scl_int;   // internal generated SCL (toggles each half period)
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= 16'd0;
            scl_int      <= 1'b1; // idle high
        end else if (en) begin
            if (prescale_cnt == 16'd0) begin
                prescale_cnt <= prer;        // reload
                scl_int      <= ~scl_int;    // toggle half‑period
            end else begin
                prescale_cnt <= prescale_cnt - 16'd1;
            end
        end else begin
            // when core disabled, keep SCL released
            prescale_cnt <= 16'd0;
            scl_int      <= 1'b1;
        end
    end

    // ------------------------------------------------------------
    // State machine for a command
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        IDLE,
        START,
        TX_BIT,
        TX_ACK,
        RX_BIT,
        RX_ACK,
        STOP,
        DONE,
        ARBIT
    } state_t;

    state_t state, nxt_state;
    logic [2:0] bit_cnt;       // counts 7..0
    logic       sda_drive;    // 0 = drive low, 1 = release (open‑drain)
    logic       scl_drive_low;// 1 = drive low, 0 = release
    logic       rx_bit;       // sampled bit
    logic       arbitration_lost;

    // next‑state combinational logic
    always_comb begin
        nxt_state = state;
        // default drive values
        sda_drive     = 1'b1; // released
        scl_drive_low = 1'b0; // released
        arbitration_lost = 1'b0;

        case (state)
            IDLE: begin
                if (sr_tip) begin // command latched
                    if (cmd_sta)       nxt_state = START;
                    else if (cmd_wr)   nxt_state = TX_BIT;
                    else if (cmd_rd)   nxt_state = RX_BIT;
                    else if (cmd_sto)  nxt_state = STOP;
                    else               nxt_state = DONE; // no operation
                end
            end
            START: begin
                // generate START condition: SDA falls while SCL high
                if (scl_int) begin          // SCL high phase
                    sda_drive = 1'b0;       // pull SDA low
                end else begin               // SCL low phase – release SCL after condition
                    scl_drive_low = 1'b0;    // release SCL (already high)
                    // after one low phase move to next part of command
                    if (cmd_wr)   nxt_state = TX_BIT;
                    else if (cmd_rd) nxt_state = RX_BIT;
                    else if (cmd_sto) nxt_state = STOP;
                    else nxt_state = DONE;
                end
            end
            TX_BIT: begin
                // transmit 8 bits MSB first
                if (!scl_int) begin // SCL low: drive data
                    sda_drive = txr[7-bit_cnt];
                end else begin      // SCL high: sample arbitration
                    if (sda_drive && sda_i == 1'b0) begin
                        // we wanted to send '1' (release) but line is forced low
                        arbitration_lost = 1'b1;
                    end
                end
                // advance bit counter on falling edge of SCL (when entering low phase)
                if (scl_int) begin // transition to low phase next cycle
                    if (bit_cnt == 3'd7) begin
                        nxt_state = TX_ACK;
                    end else begin
                        nxt_state = TX_BIT;
                    end
                end
            end
            TX_ACK: begin
                // release SDA for ACK bit, sample ACK from slave
                if (!scl_int) begin
                    sda_drive = 1'b1; // release
                end else begin
                    // SCL high: sample slave ACK
                    sr_rxack = sda_i; // 0 = ACK, 1 = NACK
                    // after ACK phase decide next step
                    if (cmd_sto)   nxt_state = STOP;
                    else           nxt_state = DONE;
                end
            end
            RX_BIT: begin
                // receive 8 bits MSB first
                if (!scl_int) begin
                    sda_drive = 1'b1; // release so slave can drive
                end else begin
                    // SCL high: sample data
                    rx_bit = sda_i;
                end
                // store sampled bit on falling edge
                if (scl_int) begin
                    rxr[7-bit_cnt] = rx_bit;
                    if (bit_cnt == 3'd7) begin
                        nxt_state = RX_ACK;
                    end else begin
                        nxt_state = RX_BIT;
                    end
                end
            end
            RX_ACK: begin
                // master sends ACK/NACK after reception based on command ACK bit
                if (!scl_int) begin
                    sda_drive = cmd_ack ? 1'b1 : 1'b0; // 0 = ACK, 1 = NACK
                end else begin
                    // after ACK bit, decide next step
                    if (cmd_sto) nxt_state = STOP;
                    else         nxt_state = DONE;
                end
            end
            STOP: begin
                // generate STOP condition: SDA rises while SCL high
                if (scl_int) begin
                    sda_drive = 1'b0; // make sure SDA low while SCL high
                end else begin
                    // SCL low: release SCL so it can go high
                    scl_drive_low = 1'b0; // release
                end
                // after SCL goes high, release SDA
                if (scl_int) begin
                    sda_drive = 1'b1; // release -> rising edge on bus
                    nxt_state = DONE;
                end
            end
            DONE: begin
                // command finished
                sr_tip  = 1'b0;
                sr_if   = 1'b1;
                nxt_state = IDLE;
            end
            ARBIT: begin
                // arbitration lost – reset status, release lines
                sr_al   = 1'b1;
                sr_if   = 1'b1;
                sr_tip  = 1'b0;
                nxt_state = IDLE;
            end
            default: nxt_state = IDLE;
        endcase

        // arbitration detection
        if (arbitration_lost) begin
            nxt_state = ARBIT;
        end
    end

    // sequential state register and counters
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            bit_cnt <= 3'd0;
        end else begin
            state   <= nxt_state;
            // bit counter handling
            case (state)
                IDLE:   bit_cnt <= 3'd0;
                TX_BIT,
                RX_BIT: if (scl_int) bit_cnt <= bit_cnt + 3'd1;
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Output drivers (open‑drain)
    // ------------------------------------------------------------
    // scl_o : 0 = drive low, 1 = released
    // drive low when we are in a state that requires low SCL and internal generator wants low
    assign scl_o = (en && ( (state == START) || (state == TX_BIT) || (state == RX_BIT) ||
                           (state == TX_ACK) || (state == RX_ACK) || (state == STOP) ) && !scl_int) )
                    ? 1'b0 : 1'b1;

    // sda_o : 0 = drive low, 1 = released
    assign sda_o = (en && !sda_drive) ? 1'b0 : 1'b1;

    // ------------------------------------------------------------
    // Status register synthesis
    // ------------------------------------------------------------
    // BUSY reflects when the bus is occupied (START until STOP)
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_busy <= 1'b0;
        end else begin
            if (state == START) sr_busy <= 1'b1;
            else if (state == STOP && nxt_state == DONE) sr_busy <= 1'b0;
        end
    end

    // AL cleared by a new START
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_al <= 1'b0;
        end else if (state == START) begin
            sr_al <= 1'b0;
        end else if (state == ARBIT) begin
            sr_al <= 1'b1;
        end
    end

    // interrupt request
    assign inta_o = sr_if && ctr[6];

    // ------------------------------------------------------------
    // Enable signal alias
    // ------------------------------------------------------------
    logic en;
    assign en = ctr[7];

endmodule
