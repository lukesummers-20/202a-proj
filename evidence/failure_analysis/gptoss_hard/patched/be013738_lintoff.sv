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
    //------------------------------------------------------------
    // Register map
    //------------------------------------------------------------
    // Prescale register (16 bits)
    logic [15:0] prer;          // PRER[15:0]
    // Control register
    logic        en;            // CTR[7]
    logic        ien;           // CTR[6]
    // Transmit / Receive registers
    logic [7:0]  txr;
    logic [7:0]  rxr;
    // Status register (read only)
    logic        sr_rxack;      // SR[7]
    logic        sr_busy;       // SR[6]
    logic        sr_al;         // SR[5]
    logic        sr_tip;        // SR[1]
    logic        sr_if;         // SR[0]

    // Command register (write only)
    typedef struct packed {
        logic sta;   // bit7
        logic sto;   // bit6
        logic rd;    // bit5
        logic wr;    // bit4
        logic ack;   // bit3 (sent after read)
        logic iack;  // bit0
    } cr_t;
    cr_t cr_cmd;

    //------------------------------------------------------------
    // Bus interface (register read/write)
    //------------------------------------------------------------
    // bus acknowledge – one cycle pulse when request seen
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
        end else begin
            // generate ack on first cycle where access is present
            if (cyc_i && stb_i && !ack_o)
                ack_o <= 1'b1;
            else
                ack_o <= 1'b0;
        end
    end

    // read data multiplexing
    always_comb begin
        case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = {en, ien, 6'd0};
            3'd3:   dat_o = txr;            // write only, read yields TXR (ignore)
            3'd4:   dat_o = {sr_rxack, sr_busy, sr_al, 3'd0,
                             sr_tip, sr_if};
            default: dat_o = 8'h00;
        endcase
    end

    // write handling
    always_ff @(posedge clk) begin
        if (rst) begin
            prer  <= 16'hFFFF;
            en    <= 1'b0;
            ien   <= 1'b0;
            txr   <= 8'h00;
            // status bits cleared
            sr_rxack <= 1'b0;
            sr_busy  <= 1'b0;
            sr_al    <= 1'b0;
            sr_tip   <= 1'b0;
            sr_if    <= 1'b0;
            // lines released
            scl_o <= 1'b1;
            sda_o <= 1'b1;
        end else begin
            // registers
            if (cyc_i && stb_i && we_i) begin
                case (adr_i)
                    3'd0:   prer[7:0]   <= dat_i;
                    3'd1:   prer[15:8]  <= dat_i;
                    3'd2: begin                 // CTR
                               en  <= dat_i[7];
                               ien <= dat_i[6];
                           end
                    3'd3:   txr <= dat_i;
                    3'd4: begin                 // CR – command handling
                               cr_cmd.sta   <= dat_i[7];
                               cr_cmd.sto   <= dat_i[6];
                               cr_cmd.rd    <= dat_i[5];
                               cr_cmd.wr    <= dat_i[4];
                               cr_cmd.ack   <= dat_i[3];
                               cr_cmd.iack  <= dat_i[0];
                           end
                    default: ; // ignore
                endcase
            end

            // clear IF on IACK
            if (cr_cmd.iack) sr_if <= 1'b0;

            // interrupt output
            inta_o <= (sr_if && ien);
        end
    end

    //------------------------------------------------------------
    // I2C core – clock generator (based on PRER)
    //------------------------------------------------------------
    logic [$clog2(16)-1:0] prescale_cnt;   // enough bits for max 0xFFFF
    logic                  scl_int;       // internal SCL level before stretching

    // prescale counter – generates a toggling signal with period 2*PRER+2
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= 16'h0;
            scl_int      <= 1'b1; // start high (released)
        end else if (en) begin
            if (prescale_cnt == 0) begin
                prescale_cnt <= prer - 1'b1;
                scl_int      <= ~scl_int;
            end else begin
                prescale_cnt <= prescale_cnt - 1'b1;
            end
        end else begin
            // core disabled – keep lines released
            scl_int <= 1'b1;
        end
    end

    // apply clock stretching: if we have released the line (scl_int=1) but external pulls low,
    // keep scl_o low until scl_i goes high again.
    always_comb begin
        if (!en) begin
            scl_o = 1'b1; // released
        end else if (scl_int) begin
            // intend to release, but respect external low
            scl_o = scl_i ? 1'b1 : 1'b0;
        end else begin
            // drive low
            scl_o = 1'b0;
        end
    end

    //------------------------------------------------------------
    // I2C command state machine
    //------------------------------------------------------------
    typedef enum logic [2:0] {
        I2C_IDLE,
        I2C_START,
        I2C_TX_BYTE,
        I2C_RX_BYTE,
        I2C_ACK_BIT,
        I2C_STOP,
        I2C_WAIT
    } i2c_state_t;

    i2c_state_t  i2c_state, i2c_state_nxt;
    logic [2:0]   bit_cnt;         // counts bits 7..0
    logic [7:0]   shift_reg;      // for TX/RX
    logic         sda_drv;        // internal drive value (0=low,1=release)
    logic         arbitration_lost;
    logic         start_cond_seen;
    logic         stop_cond_seen;

    // default assignments for combinational next-state logic
    always_comb begin
        i2c_state_nxt = i2c_state;
        sda_drv       = 1'b1; // release by default
        arbitration_lost = 1'b0;
        start_cond_seen  = 1'b0;
        stop_cond_seen   = 1'b0;
        // default keep shift_reg unchanged
        case (i2c_state)
            I2C_IDLE: begin
                if (en && (cr_cmd.sta || cr_cmd.wr || cr_cmd.rd || cr_cmd.sto)) begin
                    // command accepted
                    sr_tip = 1'b1;
                    i2c_state_nxt = I2C_START;
                end
            end
            I2C_START: begin
                // generate START condition : SDA falls while SCL high
                // Assume both lines high before start (enforced by idle state)
                // Pull SDA low
                sda_drv = 1'b0;
                // after one SCL high period, move to next state
                if (scl_int && scl_i) begin
                    start_cond_seen = 1'b1;
                    if (cr_cmd.wr) begin
                        shift_reg = txr;
                        bit_cnt   = 3'd7;
                        i2c_state_nxt = I2C_TX_BYTE;
                    end else if (cr_cmd.rd) begin
                        bit_cnt   = 3'd7;
                        i2c_state_nxt = I2C_RX_BYTE;
                    end else if (cr_cmd.sto) begin
                        i2c_state_nxt = I2C_STOP;
                    end else begin
                        i2c_state_nxt = I2C_IDLE;
                    end
                end
            end
            I2C_TX_BYTE: begin
                // drive data bits on SDA while SCL low, sample on high
                if (!scl_int) begin
                    // drive current bit
                    sda_drv = shift_reg[bit_cnt];
                end else begin
                    // SCL high – check arbitration loss
                    if (sda_drv && !sda_i) begin
                        arbitration_lost = 1'b1;
                    end
                    if (bit_cnt == 0) begin
                        // after last data bit, release SDA for ACK pulse
                        sda_drv = 1'b1;
                        i2c_state_nxt = I2C_ACK_BIT;
                    end else begin
                        bit_cnt = bit_cnt - 1'b1;
                    end
                end
            end
            I2C_RX_BYTE: begin
                // release SDA, read bits on SCL high
                if (!scl_int) begin
                    sda_drv = 1'b1; // release
                end else begin
                    // sample data bit
                    shift_reg[bit_cnt] = sda_i;
                    if (bit_cnt == 0) begin
                        // byte received, move to ACK send
                        i2c_state_nxt = I2C_ACK_BIT;
                    end else begin
                        bit_cnt = bit_cnt - 1'b1;
                    end
                end
            end
            I2C_ACK_BIT: begin
                // for write: sample ACK from slave; for read: send ACK/NACK based on CR.ACK
                if (!scl_int) begin
                    // drive ACK/NACK for read case, otherwise release for slave ACK
                    if (cr_cmd.rd) begin
                        sda_drv = cr_cmd.ack ? 1'b1 : 1'b0; // 0 = ACK (pull low)
                    end else begin
                        sda_drv = 1'b1; // release – slave drives ACK
                    end
                end else begin
                    // SCL high – capture slave ACK if write
                    if (cr_cmd.wr) begin
                        sr_rxack = sda_i; // 0=ACK, 1=NACK
                    end
                    // after ACK pulse, decide next step
                    if (cr_cmd.sto) begin
                        i2c_state_nxt = I2C_STOP;
                    end else begin
                        i2c_state_nxt = I2C_IDLE;
                    end
                end
            end
            I2C_STOP: begin
                // generate STOP: SDA rises while SCL high
                if (!scl_int) begin
                    // ensure SDA low before releasing
                    sda_drv = 1'b0;
                end else begin
                    // SCL high – release SDA to generate STOP
                    sda_drv = 1'b1;
                    if (sda_i && scl_i) begin
                        stop_cond_seen = 1'b1;
                    end
                    // command finished
                    i2c_state_nxt = I2C_IDLE;
                end
            end
            default: begin
                i2c_state_nxt = I2C_IDLE;
            end
        endcase
    end

    // sequential state update and side‑effects
    always_ff @(posedge clk) begin
        if (rst) begin
            i2c_state    <= I2C_IDLE;
            sr_busy      <= 1'b0;
            sr_al        <= 1'b0;
            sr_tip       <= 1'b0;
            sr_if        <= 1'b0;
            rxr          <= 8'h00;
            sda_o        <= 1'b1; // released
        end else begin
            i2c_state <= i2c_state_nxt;

            // drive SDA output
            sda_o <= sda_drv;

            // update status bits on events
            if (start_cond_seen) sr_busy <= 1'b1;
            if (stop_cond_seen)  sr_busy <= 1'b0;

            // arbitration loss handling
            if (arbitration_lost) begin
                sr_al   <= 1'b1;
                sr_if   <= 1'b1;
                sr_tip  <= 1'b0;
                // release lines for 4 cycles (simple implementation – immediate)
                sda_o   <= 1'b1;
                scl_o   <= 1'b1;
                i2c_state <= I2C_IDLE;
            end

            // when a read command finishes, capture received byte
            if (i2c_state == I2C_ACK_BIT && cr_cmd.rd && !cr_cmd.sto) begin
                rxr <= shift_reg;
            end

            // command completion sets IF and clears TIP
            if (i2c_state == I2C_IDLE && (cr_cmd.wr || cr_cmd.rd || cr_cmd.sto)) begin
                sr_if  <= 1'b1;
                sr_tip <= 1'b0;
            end
        end
    end

endmodule
