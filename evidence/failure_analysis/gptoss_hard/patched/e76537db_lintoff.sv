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
    // --------------------------------------------------------------------
    // Register map
    // --------------------------------------------------------------------
    // Prescale register (16‑bit)
    logic [7:0] prer_lo; // address 0
    logic [7:0] prer_hi; // address 1

    // Control register
    typedef struct packed {
        logic en;
        logic ien;
        logic [5:0] res;
    } ctr_t;
    ctr_t ctr;

    // Transmit / Receive registers
    logic [7:0] txr;
    logic [7:0] rxr;

    // Command register (write only) and status register (read only)
    typedef struct packed {
        logic sta;
        logic sto;
        logic rd;
        logic wr;
        logic ack;
        logic [1:0] res;
        logic iack;
    } cr_t;
    cr_t cr;

    typedef struct packed {
        logic rxack; // bit 7
        logic busy;  // bit 6
        logic al;    // bit 5
        logic [2:0] zero2; // bits 4‑2
        logic tip;  // bit 1
        logic if_;   // bit 0
    } sr_t;
    sr_t sr;

    // --------------------------------------------------------------------
    // Register read data mux
    // --------------------------------------------------------------------
    always_comb begin
        case (adr_i)
            3'd0:   dat_o = prer_lo;
            3'd1:   dat_o = prer_hi;
            3'd2:   dat_o = {ctr.en, ctr.ien, ctr.res};
            3'd3:   dat_o = rxr;               // read‑only
            3'd4:   dat_o = {sr.rxack, sr.busy, sr.al, sr.zero2, sr.tip, sr.if_};
            default: dat_o = 8'h00;
        endcase
    end

    // --------------------------------------------------------------------
    // Bus acknowledge generation
    // --------------------------------------------------------------------
    logic ack_pending;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o      <= 1'b0;
            ack_pending<= 1'b0;
        end else begin
            if (cyc_i && stb_i && !ack_pending) begin
                ack_o      <= 1'b1;
                ack_pending<= 1'b1;
            end else begin
                ack_o      <= 1'b0;
                ack_pending<= 1'b0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Register write handling
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_lo   <= 8'hFF;
            prer_hi   <= 8'hFF;
            ctr       <= '{en:1'b0, ien:1'b0, res:6'h0};
            txr       <= 8'h00;
            cr        <= '{sta:1'b0, sto:1'b0, rd:1'b0, wr:1'b0,
                         ack:1'b0, res:2'h0, iack:1'b0};
            // status bits are cleared by reset (SR = 0)
            sr        <= '{default:1'b0};
        end else begin
            // writeable registers
            if (cyc_i && stb_i && we_i && !ack_pending) begin
                case (adr_i)
                    3'd0: prer_lo <= dat_i;
                    3'd1: prer_hi <= dat_i;
                    3'd2: begin
                        ctr.en  <= dat_i[7];
                        ctr.ien <= dat_i[6];
                    end
                    3'd3: txr    <= dat_i;
                    3'd4: begin
                        cr      <= dat_i;
                        // IACK clears IF
                        if (dat_i[0]) sr.if_ <= 1'b0;
                        // STA clears arbitration lost flag
                        if (dat_i[7]) sr.al <= 1'b0;
                    end
                    default: ; // no action
                endcase
            end

            // command start logic
            if (!sr.tip && (cr.sta || cr.sto || cr.wr || cr.rd) && ctr.en) begin
                // capture command bits
                sr.tip   <= (cr.wr || cr.rd) ? 1'b1 : sr.tip;
                // BUSY will be managed by start/stop detection
            end
        end
    end

    // --------------------------------------------------------------------
    // Prescale counter and generated SCL internal enable
    // --------------------------------------------------------------------
    logic [15:0] prescale_cnt;
    logic        scl_int_low; // internal low‑phase indicator
    logic [15:0] P; // P = PRER + 1

    assign P = {prer_hi, prer_lo} + 16'd1;

    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt   <= 16'd0;
            scl_int_low    <= 1'b1; // start with low phase
        end else begin
            if (prescale_cnt == 16'd0) begin
                prescale_cnt <= P - 1;
                scl_int_low  <= ~scl_int_low;
            end else begin
                prescale_cnt <= prescale_cnt - 1;
            end
        end
    end

    // --------------------------------------------------------------------
    // Open‑drain line drivers
    // --------------------------------------------------------------------
    // scl_o is driven low during low phase when we own the bus, otherwise released
    // sda_o is driven according to state machine (see later)
    assign scl_o = scl_int_low ? 1'b0 : 1'b1; // 0 = pull low, 1 = release

    // --------------------------------------------------------------------
    // Command state machine
    // --------------------------------------------------------------------
    typedef enum logic [2:0] {
        CMD_IDLE,
        CMD_START,
        CMD_WRITE_BYTE,
        CMD_READ_BYTE,
        CMD_ACK_BIT,
        CMD_STOP,
        CMD_DONE
    } cmd_state_t;

    cmd_state_t   cmd_state, cmd_state_next;
    logic [2:0]   bit_cnt;          // 0‑7 for data bits
    logic [7:0]   shift_reg;        // temporary shift register
    logic         ack_bit;          // sampled ACK from slave
    logic         sda_o_reg;        // registered output for sda_o
    logic         start_cond;       // flag to generate start
    logic         stop_cond;        // flag to generate stop

    // Sequential state register
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_state   <= CMD_IDLE;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;
            ack_bit     <= 1'b0;
            sda_o_reg   <= 1'b1; // released
        end else begin
            cmd_state   <= cmd_state_next;
            // manage counters and shift register per state
            case (cmd_state)
                CMD_IDLE: begin
                    if (!sr.tip && (cr.sta || cr.wr || cr.rd || cr.sto) && ctr.en) begin
                        // capture data for write
                        if (cr.wr) shift_reg <= txr;
                        if (cr.rd) shift_reg <= 8'd0;
                    end
                end
                CMD_START: begin
                    // start condition generated in a single low‑phase
                end
                CMD_WRITE_BYTE,
                CMD_READ_BYTE: begin
                    if (scl_int_low) begin
                        // during low phase we may change sda_o
                        // nothing to do here
                    end else begin
                        // on rising edge (high phase) capture/transmit bits
                        if (cmd_state == CMD_WRITE_BYTE) begin
                            // shift out MSB first
                            shift_reg <= {shift_reg[6:0], 1'b0};
                        end else begin
                            // shift in from SDA
                            shift_reg <= {shift_reg[6:0], sda_i};
                        end
                        if (bit_cnt == 3'd7) begin
                            // after 8th bit move to ACK phase
                            bit_cnt <= 3'd0;
                        end else begin
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                end
                CMD_ACK_BIT: begin
                    if (!scl_int_low) begin
                        // sample ACK while SCL high
                        ack_bit <= sda_i;
                    end
                end
                CMD_STOP: begin
                    // stop condition generated in one low phase
                end
                CMD_DONE: begin
                    // update status bits
                    sr.if_   <= 1'b1;
                    sr.tip   <= 1'b0;
                    sr.rxack <= ack_bit;
                    if (cr.rd) rxr <= shift_reg;
                    // BUSY handling based on start/stop condition detection
                    if (cr.sto) sr.busy <= 1'b0;
                    else if (cr.sta) sr.busy <= 1'b1;
                end
            endcase
        end
    end

    // Next‑state logic
    always_comb begin
        // default
        cmd_state_next = cmd_state;
        sda_o_reg      = 1'b1; // released
        start_cond     = 1'b0;
        stop_cond      = 1'b0;

        case (cmd_state)
            CMD_IDLE: begin
                if (!sr.tip && (cr.sta || cr.wr || cr.rd) && ctr.en) begin
                    cmd_state_next = CMD_START;
                end
            end
            CMD_START: begin
                // generate start condition: while SCL high, pull SDA low
                if (scl_int_low) begin
                    // keep SCL low, wait for next high phase
                    sda_o_reg = 1'b0; // pull low
                end else begin
                    // SCL high, SDA low gives start
                    start_cond = 1'b1;
                    // after one high phase move to data phase
                    if (cr.wr) cmd_state_next = CMD_WRITE_BYTE;
                    else if (cr.rd) cmd_state_next = CMD_READ_BYTE;
                    else if (cr.sto) cmd_state_next = CMD_STOP;
                end
                sda_o_reg = 1'b0; // hold low for start
            end
            CMD_WRITE_BYTE: begin
                // drive SDA during low phase according to MSB of shift_reg
                if (scl_int_low) begin
                    sda_o_reg = shift_reg[7];
                end else begin
                    sda_o_reg = 1'b1; // release during high phase
                end
                // After 8 bits advance
                if (bit_cnt == 3'd7 && !scl_int_low) begin
                    cmd_state_next = CMD_ACK_BIT;
                end
            end
            CMD_READ_BYTE: begin
                // release SDA during low phase, sample during high
                if (scl_int_low) begin
                    sda_o_reg = 1'b1; // release
                end else begin
                    sda_o_reg = 1'b1; // still release
                end
                // After 8 bits advance
                if (bit_cnt == 3'd7 && !scl_int_low) begin
                    cmd_state_next = CMD_ACK_BIT;
                end
            end
            CMD_ACK_BIT: begin
                // for write we sample ACK; for read we drive ACK (cr.ack)
                if (cr.wr) begin
                    // master releases SDA during ACK phase
                    sda_o_reg = 1'b1;
                end else if (cr.rd) begin
                    // drive ACK/NACK according to cr.ack (0=ACK low)
                    if (scl_int_low) begin
                        sda_o_reg = cr.ack ? 1'b1 : 1'b0;
                    end else begin
                        sda_o_reg = 1'b1; // release after high
                    end
                end
                // after ACK phase move to STOP or DONE
                if (!scl_int_low) begin
                    if (cr.sto) cmd_state_next = CMD_STOP;
                    else cmd_state_next = CMD_DONE;
                end
            end
            CMD_STOP: begin
                // generate stop: while SCL high, raise SDA
                if (scl_int_low) begin
                    sda_o_reg = 1'b0; // ensure SDA low while SCL low
                end else begin
                    sda_o_reg = 1'b1; // release SDA while SCL high => stop
                    stop_cond = 1'b1;
                    cmd_state_next = CMD_DONE;
                end
            end
            CMD_DONE: begin
                // return to idle
                cmd_state_next = CMD_IDLE;
            end
            default: cmd_state_next = CMD_IDLE;
        endcase
    end

    // Drive the SDA output
    assign sda_o = sda_o_reg;

    // --------------------------------------------------------------------
    // Interrupt request
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= (sr.if_ && ctr.ien);
        end
    end

    // --------------------------------------------------------------------
    // Arbitration lost detection (simplified)
    // --------------------------------------------------------------------
    // In a full implementation we would monitor contention on SDA while
    // we are driving a high bit.  For this concise version we set AL only
    // when a stop is observed on the bus while we are not the one issuing
    // it.
    logic sda_falling, scl_high;
    assign scl_high = scl_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            sr.al <= 1'b0;
        end else begin
            // detect STOP condition on bus (SDA rising while SCL high)
            if (sda_i && sda_falling && scl_high && !cr.sto) begin
                sr.al <= 1'b1;
                sr.if_ <= 1'b1;
                sr.tip <= 1'b0;
            end
        end
    end

    // Track SDA falling edge
    logic sda_i_d;
    always_ff @(posedge clk) begin
        sda_i_d <= sda_i;
    end
    assign sda_falling = (sda_i_d == 1'b1) && (sda_i == 1'b0);

endmodule
