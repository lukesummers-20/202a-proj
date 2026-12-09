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
    // Register map
    // ------------------------------------------------------------
    logic [15:0] prer;   // prescale register
    logic [7:0]  ctr;    // control register
    logic [7:0]  txr;    // transmit register
    logic [7:0]  rxr;    // receive register
    logic [7:0]  cr;    // command register (write only)
    // Status register fields
    logic        sr_rxack;  // bit 7
    logic        sr_busy;   // bit 6
    logic        sr_al;     // bit 5
    logic        sr_tip;    // bit 1
    logic        sr_if;     // bit 0

    // ------------------------------------------------------------
    // Bus interface handling
    // ------------------------------------------------------------
    logic        we_reg;
    logic [2:0]  adr_reg;
    logic [7:0]  dat_reg;
    logic        request;   // a new bus transaction has been captured

    // capture a transaction
    always_ff @(posedge clk) begin
        if (rst) begin
            we_reg    <= 1'b0;
            adr_reg   <= 3'd0;
            dat_reg   <= 8'd0;
            request   <= 1'b0;
        end else begin
            if (cyc_i && stb_i && !ack_o) begin
                we_reg    <= we_i;
                adr_reg   <= adr_i;
                dat_reg   <= dat_i;
                request   <= 1'b1;
            end else begin
                request   <= 1'b0;
            end
        end
    end

    // generate ack_o – one cycle pulse
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= (cyc_i && stb_i && !ack_o) ? 1'b1 : 1'b0;
        end
    end

    // read data multiplexing
    always_comb begin
        case (adr_reg)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = rxr;          // read from RXR
            3'd4:   dat_o = {sr_rxack, sr_busy, sr_al, 3'd0, sr_tip, sr_if};
            default:dat_o = 8'd0;
        endcase
    end

    // ------------------------------------------------------------
    // Register write handling
    // ------------------------------------------------------------
    // write to PRER
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
        end else if (request && we_reg) begin
            case (adr_reg)
                3'd0: prer[7:0]   <= dat_reg;
                3'd1: prer[15:8]  <= dat_reg;
                default: ;
            endcase
        end
    end

    // write to CTR
    always_ff @(posedge clk) begin
        if (rst) begin
            ctr <= 8'd0;
        end else if (request && we_reg && adr_reg==3'd2) begin
            ctr <= dat_reg & 8'hC0; // only EN (7) and IEN (6) are writable
        end
    end

    // write to TXR
    always_ff @(posedge clk) begin
        if (rst) begin
            txr <= 8'd0;
        end else if (request && we_reg && adr_reg==3'd3) begin
            txr <= dat_reg;
        end
    end

    // write to CR – command handling
    logic cmd_start;               // indicates a new command should start
    logic [7:0] cr_latched;        // latched command bits

    always_ff @(posedge clk) begin
        if (rst) begin
            cr_latched <= 8'd0;
            cmd_start  <= 1'b0;
        end else begin
            cmd_start <= 1'b0;
            if (request && we_reg && adr_reg==3'd4) begin
                cr_latched <= dat_reg;
                // IACK handling – clear IF
                if (dat_reg[0]) sr_if <= 1'b0;
                // Command start detection (EN must be set)
                if (ctr[7] && (dat_reg[7] || dat_reg[6] || dat_reg[5] || dat_reg[4])) begin
                    // ignore if a command is already in progress (TIP=1)
                    if (!sr_tip) begin
                        cmd_start <= 1'b1;
                        sr_tip    <= 1'b1;   // TIP becomes active
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------
    // I2C timing generation (prescaler)
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_START,
        ST_BIT,
        ST_ACK,
        ST_STOP,
        ST_DONE
    } fsm_state_t;

    fsm_state_t state, next_state;

    // prescaler counter – counts P = PRER+1 cycles for each SCL phase
    logic [15:0] prescale_cnt;
    logic        scl_internal;   // internal generated clock (high when 1)

    // compute P
    wire [15:0] P = prer + 16'd1;

    // counter for generating SCL phases
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= 16'd0;
            scl_internal <= 1'b1; // idle high
        end else if (sr_tip) begin // only count when a command is active
            if (prescale_cnt == 16'd0) begin
                prescale_cnt <= P - 16'd1;
                scl_internal <= ~scl_internal;
            end else begin
                prescale_cnt <= prescale_cnt - 16'd1;
            end
        end else begin
            // keep lines released when not busy
            scl_internal <= 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Bus state machine
    // ------------------------------------------------------------
    logic [3:0] bit_cnt;  // counts bits 0..7
    logic       ack_sampled; // for WR ACK sampling
    logic [7:0] shift_reg; // TX/RX shift register

    // Capture external start/stop conditions for BUSY flag
    logic sda_i_dly, scl_i_dly;
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_i_dly <= 1'b1;
            scl_i_dly <= 1'b1;
        end else begin
            sda_i_dly <= sda_i;
            scl_i_dly <= scl_i;
        end
    end

    // Detect external start (SDA falling while SCL high)
    wire ext_start = (sda_i_dly == 1'b1) && (sda_i == 1'b0) && (scl_i == 1'b1);
    // Detect external stop (SDA rising while SCL high)
    wire ext_stop  = (sda_i_dly == 1'b0) && (sda_i == 1'b1) && (scl_i == 1'b1);

    // Update BUSY flag
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_busy <= 1'b0;
        end else begin
            if (ext_start) sr_busy <= 1'b1;
            if (ext_stop)  sr_busy <= 1'b0;
        end
    end

    // Arbitration lost detection
    logic arbitration_lost;
    always_ff @(posedge clk) begin
        if (rst) begin
            arbitration_lost <= 1'b0;
        end else begin
            // When we are supposed to send a '1' (release SDA) but SDA is low while SCL is high
            if (scl_i == 1'b1 && sda_o == 1'b1 && sda_i == 1'b0 && (state == ST_BIT || state == ST_ACK))
                arbitration_lost <= 1'b1;
            // Stop condition seen on bus while we are not generating it
            else if (ext_stop && (state != ST_STOP))
                arbitration_lost <= 1'b1;
            else if (sr_tip == 1'b0) // cleared when command finishes
                arbitration_lost <= 1'b0;
        end
    end

    // State transition
    always_comb begin
        next_state = state;
        case (state)
            ST_IDLE: begin
                if (cmd_start) begin
                    next_state = cr_latched[7] ? ST_START : ST_BIT; // STA set → start
                end
            end
            ST_START: begin
                // after one full SCL high→low transition we move to BIT phase
                if (scl_internal == 1'b0) next_state = ST_BIT;
            end
            ST_BIT: begin
                if (bit_cnt == 4'd8) begin
                    next_state = ST_ACK;
                end
            end
            ST_ACK: begin
                // after ninth clock we go to STOP or DONE
                if (cr_latched[6]) begin // STO set
                    next_state = ST_STOP;
                end else begin
                    next_state = ST_DONE;
                end
            end
            ST_STOP: begin
                if (scl_internal == 1'b1) begin // stop generated after SCL high phase
                    next_state = ST_DONE;
                end
            end
            ST_DONE: begin
                next_state = ST_IDLE;
            end
            default: next_state = ST_IDLE;
        endcase

        // arbitration loss aborts command
        if (arbitration_lost) next_state = ST_DONE;
    end

    // State register
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= ST_IDLE;
        end else begin
            state <= next_state;
        end
    end

    // Bit counter and shift register handling
    always_ff @(posedge clk) begin
        if (rst) begin
            bit_cnt   <= 4'd0;
            shift_reg <= 8'd0;
        end else if (sr_tip) begin
            if (state == ST_BIT && scl_internal == 1'b1) begin
                // falling edge of internal SCL → we sample/drive next bit
                if (cr_latched[5]) begin // WR
                    shift_reg <= {shift_reg[6:0], 1'b0};
                end else if (cr_latched[4]) begin // RD
                    shift_reg <= {shift_reg[6:0], sda_i};
                end
                bit_cnt <= bit_cnt + 4'd1;
            end else if (state == ST_IDLE) begin
                bit_cnt <= 4'd0;
            end
        end
    end

    // Drive SDA and SCL outputs (open-drain, release = 1)
    always_comb begin
        // defaults – released
        scl_o = 1'b1;
        sda_o = 1'b1;

        // When core controls the clock line, drive low during low phase
        if (sr_tip) begin
            if (scl_internal == 1'b0) scl_o = 1'b0; // pull low
        end

        // Data line handling per state
        case (state)
            ST_START: begin
                // generate START: SDA low while SCL stays high
                if (scl_internal == 1'b1) sda_o = 1'b0;
            end
            ST_BIT: begin
                if (cr_latched[5]) begin // WR – drive bits
                    if (scl_internal == 1'b1) sda_o = shift_reg[7];
                end else if (cr_latched[4]) begin // RD – release line
                    sda_o = 1'b1;
                end
            end
            ST_ACK: begin
                if (cr_latched[5]) begin // after WR, sample ACK from slave
                    // release SDA and sample during ninth clock high
                    sda_o = 1'b1;
                end else if (cr_latched[4]) begin // after RD, send ACK/NACK
                    if (scl_internal == 1'b1) begin
                        // ACK bit from core: 0 = pull low, 1 = release
                        sda_o = cr_latched[3] ? 1'b1 : 1'b0;
                    end else begin
                        sda_o = 1'b1; // released during low phase
                    end
                end
            end
            ST_STOP: begin
                // generate STOP: SDA low while SCL low, then release SCL, then release SDA
                if (scl_internal == 1'b0) begin
                    sda_o = 1'b0;
                end else begin
                    sda_o = 1'b1; // released when SCL is high
                end
            end
            default: begin
                // idle – both released
            end
        endcase
    end

    // Capture ACK from slave after a write
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_rxack <= 1'b0;
        end else if (state == ST_ACK && cr_latched[5] && scl_internal == 1'b1) begin
            sr_rxack <= ~sda_i; // ACK = 0 (slave pulls low) → sr_rxack = 1, otherwise 0
        end
    end

    // Store received byte after RD
    always_ff @(posedge clk) begin
        if (rst) begin
            rxr <= 8'd0;
        end else if (state == ST_ACK && cr_latched[4] && scl_internal == 1'b1) begin
            rxr <= shift_reg;
        end
    end

    // Command completion – set IF and clear TIP, update BUSY, AL etc.
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_if   <= 1'b0;
            sr_tip  <= 1'b0;
            sr_al   <= 1'b0;
        end else if (state == ST_DONE) begin
            sr_if  <= 1'b1;               // command finished
            sr_tip <= 1'b0;
            if (arbitration_lost) begin
                sr_al <= 1'b1;
            end else begin
                sr_al <= 1'b0;
            end
            // STA clears AL (already handled by command start logic)
        end else if (arbitration_lost) begin
            sr_if   <= 1'b1;
            sr_tip  <= 1'b0;
            sr_al   <= 1'b1;
        end
    end

    // Interrupt output
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= sr_if && ctr[6]; // IF && IEN
        end
    end

endmodule
