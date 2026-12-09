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
    // Register map
    //===================================================================
    // PRER (prescaler) – 16 bits, split into two 8‑bit registers
    logic [15:0] prer;        // prescaler value (P = prer+1)
    // CTR – control
    logic        ctr_en;      // EN  bit
    logic        ctr_ien;     // IEN bit
    // TXR / RXR
    logic [7:0]  txr;         // transmit register
    logic [7:0]  rxr;         // receive register (read‑only)
    // SR – status register
    logic        sr_rxack;    // bit 7
    logic        sr_busy;     // bit 6
    logic        sr_al;       // bit 5
    logic        sr_tip;      // bit 1
    logic        sr_if;       // bit 0

    //===================================================================
    // Bus interface – read/write registers
    //===================================================================
    // byte to be presented on the bus during a read transaction
    assign dat_o = (adr_i==3'd0) ? prer[7:0]  :
                  (adr_i==3'd1) ? prer[15:8] :
                  (adr_i==3'd2) ? {ctr_en, ctr_ien, 6'd0} :
                  (adr_i==3'd3) ? rxr :
                  (adr_i==3'd4) ? {sr_rxack, sr_busy, sr_al, 3'd0, sr_tip, sr_if} :
                                  8'd0;

    // Acknowledge generation – single‑cycle pulse
    logic ack_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_d <= 1'b0;
        end else begin
            ack_d <= cyc_i && stb_i && !ack_d; // pulse one cycle
        end
    end
    assign ack_o = ack_d;

    // Register write handling
    always_ff @(posedge clk) begin
        if (rst) begin
            prer      <= 16'hFFFF;
            ctr_en    <= 1'b0;
            ctr_ien   <= 1'b0;
            txr       <= 8'd0;
            // rxr cleared on reset (optional)
            sr_rxack  <= 1'b0;
            sr_busy   <= 1'b0;
            sr_al     <= 1'b0;
            sr_tip    <= 1'b0;
            sr_if     <= 1'b0;
        end else if (cyc_i && stb_i && we_i) begin
            case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: begin
                        ctr_en  <= dat_i[7];
                        ctr_ien <= dat_i[6];
                      end
                3'd3: txr         <= dat_i;          // write transmit register
                3'd4: begin
                        // command register is write‑only; handled separately
                        // only the IACK bit is processed here
                        if (dat_i[0]) sr_if <= 1'b0; // IACK – clear IF
                      end
                default: ; // no action
            endcase
        end
    end

    //===================================================================
    // Command register decoding (write‑only, address 4)
    //===================================================================
    typedef struct packed {
        logic sta;   // bit7
        logic sto;   // bit6
        logic rd;    // bit5
        logic wr;    // bit4
        logic ack;   // bit3
        logic iack;  // bit0
    } cmd_t;
    cmd_t cmd_reg, cmd_latched;

    // latch command when written and core enabled
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_reg <= '{default:0};
            cmd_latched <= '{default:0};
        end else if (cyc_i && stb_i && we_i && adr_i==3'd4) begin
            cmd_reg.sta  <= dat_i[7];
            cmd_reg.sto  <= dat_i[6];
            cmd_reg.rd   <= dat_i[5];
            cmd_reg.wr   <= dat_i[4];
            cmd_reg.ack  <= dat_i[3];
            cmd_reg.iack <= dat_i[0];
        end
        // capture command when core enabled and a new command is issued
        if (ctr_en && (cmd_reg.sta || cmd_reg.sto || cmd_reg.wr || cmd_reg.rd)) begin
            cmd_latched <= cmd_reg;
        end
    end

    //===================================================================
    // I2C clock generator (using prescaler)
    //===================================================================
    // P = prer + 1   – number of system clocks per SCL half‑period
    logic [15:0] clk_cnt;
    logic        scl_int;          // internal generated SCL (0 = low, 1 = high)
    logic        scl_int_prev;
    logic        scl_tick;        // rising edge of scl_int

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt       <= 16'd0;
            scl_int       <= 1'b1;
            scl_int_prev  <= 1'b1;
        end else if (ctr_en) begin
            if (clk_cnt == 16'd0) begin
                clk_cnt   <= prer;                 // count P-1 cycles (P = prer+1)
                scl_int   <= ~scl_int;            // toggle
            end else begin
                clk_cnt   <= clk_cnt - 16'd1;
            end
            scl_int_prev <= scl_int;
        end else begin
            // when disabled keep line released
            scl_int       <= 1'b1;
            scl_int_prev  <= 1'b1;
            clk_cnt       <= 16'd0;
        end
    end
    assign scl_tick = (scl_int == 1'b1) && (scl_int_prev == 1'b0); // rising edge

    // Drive SCL output (open‑drain)
    //   low  -> pull low (scl_o=0)
    //   high -> release (scl_o=1) – external line may be stretched low
    assign scl_o = (scl_int==1'b0) ? 1'b0 : 1'b1;

    //===================================================================
    // I2C state machine – command execution
    //===================================================================
    typedef enum logic [3:0] {
        I2C_IDLE,
        I2C_START,
        I2C_TX_BIT,
        I2C_TX_ACK,
        I2C_RX_BIT,
        I2C_RX_ACK,
        I2C_STOP,
        I2C_DONE
    } i2c_state_e;

    i2c_state_e  i2c_state, i2c_next;
    logic [2:0]  bit_cnt;          // 0..7 for byte transfer
    logic [7:0]  shift_reg;        // shift register for TX/RX

    // default next‑state logic
    always_comb begin
        i2c_next = i2c_state;
        case (i2c_state)
            I2C_IDLE: begin
                if (ctr_en && (cmd_latched.sta || cmd_latched.wr || cmd_latched.rd)) begin
                    if (cmd_latched.sta)           i2c_next = I2C_START;
                    else if (cmd_latched.wr)       i2c_next = I2C_TX_BIT;
                    else if (cmd_latched.rd)       i2c_next = I2C_RX_BIT;
                end
            end
            I2C_START: begin
                if (scl_tick) i2c_next = (cmd_latched.wr) ? I2C_TX_BIT :
                                         (cmd_latched.rd) ? I2C_RX_BIT :
                                         I2C_DONE;
            end
            I2C_TX_BIT: begin
                if (scl_tick) begin
                    if (bit_cnt == 3'd7) i2c_next = I2C_TX_ACK;
                    else                 i2c_next = I2C_TX_BIT;
                end
            end
            I2C_TX_ACK: begin
                if (scl_tick) i2c_next = (cmd_latched.sto) ? I2C_STOP : I2C_DONE;
            end
            I2C_RX_BIT: begin
                if (scl_tick) begin
                    if (bit_cnt == 3'd7) i2c_next = I2C_RX_ACK;
                    else                 i2c_next = I2C_RX_BIT;
                end
            end
            I2C_RX_ACK: begin
                if (scl_tick) i2c_next = (cmd_latched.sto) ? I2C_STOP : I2C_DONE;
            end
            I2C_STOP: begin
                if (scl_tick) i2c_next = I2C_DONE;
            end
            I2C_DONE: begin
                i2c_next = I2C_IDLE;
            end
            default: i2c_next = I2C_IDLE;
        endcase
    end

    // sequential state register & auxiliary counters
    always_ff @(posedge clk) begin
        if (rst) begin
            i2c_state <= I2C_IDLE;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            // status bits clear
            sr_rxack  <= 1'b0;
            sr_busy   <= 1'b0;
            sr_al     <= 1'b0;
            sr_tip    <= 1'b0;
            sr_if     <= 1'b0;
        end else begin
            i2c_state <= i2c_next;

            // TIP handling – set when a read or write command starts, clear at DONE
            if (i2c_state==I2C_IDLE && (i2c_next==I2C_START || i2c_next==I2C_TX_BIT || i2c_next==I2C_RX_BIT))
                sr_tip <= 1'b1;
            else if (i2c_state==I2C_DONE)
                sr_tip <= 1'b0;

            // BUSY flag – set after a START, cleared after a STOP
            if (i2c_state==I2C_START && scl_tick)
                sr_busy <= 1'b1;
            else if (i2c_state==I2C_STOP && scl_tick)
                sr_busy <= 1'b0;

            // Bit counter
            if (i2c_state==I2C_TX_BIT || i2c_state==I2C_RX_BIT) begin
                if (scl_tick) bit_cnt <= bit_cnt + 3'd1;
            end else begin
                bit_cnt <= 3'd0;
            end

            // Shift register handling for TX
            if (i2c_state==I2C_TX_BIT && scl_tick) begin
                shift_reg <= {shift_reg[6:0], 1'b0}; // shift left after driving MSB
            end

            // Load shift register with TX byte at start of transmission
            if (i2c_state==I2C_START && cmd_latched.wr && scl_tick) begin
                shift_reg <= txr;
            end

            // TX ACK capture
            if (i2c_state==I2C_TX_ACK && scl_tick) begin
                sr_rxack <= sda_i; // 0 = slave ACKed
            end

            // RX bit capture
            if (i2c_state==I2C_RX_BIT && scl_tick) begin
                shift_reg <= {shift_reg[6:0], sda_i};
            end

            // Load received byte into RXR at end of reception
            if (i2c_state==I2C_RX_ACK && scl_tick) begin
                rxr <= shift_reg;
            end

            // Send ACK after a read (core generated)
            if (i2c_state==I2C_RX_ACK && scl_tick) begin
                // drive ACK bit according to command ACK flag
                // 0 = ACK (pull low), 1 = NACK (release)
                // Handled in output driver below
                ;
            end

            // Command completion – set IF and clear AL (if a new STA is issued)
            if (i2c_state==I2C_DONE && scl_tick) begin
                sr_if <= 1'b1;
                if (cmd_latched.sta) sr_al <= 1'b0; // new START clears arbitration lost flag
            end
        end
    end

    //===================================================================
    // Output drivers for SDA (open‑drain)
    //===================================================================
    logic sda_drive; // 0 = pull low, 1 = release
    always_comb begin
        // default release line
        sda_drive = 1'b1;

        case (i2c_state)
            I2C_START: begin
                // generate START: SDA low while SCL high
                if (scl_int == 1'b1) sda_drive = 1'b0;
            end
            I2C_TX_BIT: begin
                // drive data bit during low phase; data must be stable while SCL high
                if (scl_int == 1'b0) begin
                    sda_drive = shift_reg[7]; // MSB of remaining bits
                end else begin
                    sda_drive = 1'b1; // release during high
                end
            end
            I2C_TX_ACK: begin
                // ninth clock – release line, sample slave ACK (handled elsewhere)
                sda_drive = 1'b1;
            end
            I2C_RX_BIT: begin
                // during reception we always release the line
                sda_drive = 1'b1;
            end
            I2C_RX_ACK: begin
                // drive ACK/NACK bit on ninth clock pulse
                if (scl_int == 1'b0) begin
                    sda_drive = cmd_latched.ack ? 1'b1 : 1'b0;
                end else begin
                    sda_drive = 1'b1;
                end
            end
            I2C_STOP: begin
                // generate STOP: SDA high while SCL high
                if (scl_int == 1'b1) sda_drive = 1'b1; // release
                else sda_drive = 1'b0; // keep low while clock low
            end
            default: sda_drive = 1'b1;
        endcase
    end
    assign sda_o = sda_drive;

    //===================================================================
    // Interrupt generation
    //===================================================================
    always_comb begin
        inta_o = (sr_if && ctr_ien);
    end

endmodule
