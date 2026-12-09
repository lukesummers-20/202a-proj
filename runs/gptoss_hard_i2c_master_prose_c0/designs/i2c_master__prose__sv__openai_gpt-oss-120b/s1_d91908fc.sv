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
    // PRER – prescale register (16 bits split)
    logic [15:0] prer;
    // CTR – control register
    logic [7:0]  ctr;
    // TXR – transmit register
    logic [7:0]  txr;
    // RXR – receive register
    logic [7:0]  rxr;
    // Command register (latched)
    typedef struct packed {
        logic       sta;
        logic       sto;
        logic       rd;
        logic       wr;
        logic       ack;
        logic       iack;
    } cmd_t;
    cmd_t        cr_cmd;
    // Status register (read‑only)
    typedef struct packed {
        logic       rxack; // bit7
        logic       busy;  // bit6
        logic       al;    // bit5
        logic       tip;   // bit1
        logic       iflag; // bit0
        logic [4:0] unused;
    } sr_t;
    sr_t         sr;

    // ------------------------------------------------------------
    // Bus‐interface handling (ack_o, dat_o)
    // ------------------------------------------------------------
    logic        ack_reg;
    always_ff @(posedge clk) begin
        if (rst)
            ack_reg <= 1'b0;
        else if (cyc_i && stb_i)
            ack_reg <= 1'b1;      // one‑cycle acknowledge
        else
            ack_reg <= 1'b0;
    end
    assign ack_o = ack_reg;

    // read data multiplexing
    always_comb begin
        dat_o = 8'h00;
        if (cyc_i && stb_i && !we_i) begin
            unique case (adr_i)
                3'd0:   dat_o = prer[7:0];
                3'd1:   dat_o = prer[15:8];
                3'd2:   dat_o = ctr;
                3'd3:   dat_o = rxr;
                3'd4:   dat_o = sr;
                default: dat_o = 8'h00;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Register write handling
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer  <= 16'hFFFF;
            ctr   <= 8'h00;
            txr   <= 8'h00;
            cr_cmd <= '{default:0};
        end else if (cyc_i && stb_i && we_i) begin
            unique case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: ctr         <= dat_i & 8'hC0; // only EN and IEN are writable
                3'd3: txr         <= dat_i;
                3'd4: begin
                    cr_cmd.sta  <= dat_i[7];
                    cr_cmd.sto  <= dat_i[6];
                    cr_cmd.rd   <= dat_i[5];
                    cr_cmd.wr   <= dat_i[4];
                    cr_cmd.ack  <= dat_i[3];
                    cr_cmd.iack <= dat_i[0];
                end
                default: ; // no operation
            endcase
        end
    end

    // ------------------------------------------------------------
    // Interrupt handling
    // ------------------------------------------------------------
    assign inta_o = sr.iflag && ctr[6]; // IF && IEN

    // ------------------------------------------------------------
    // Clock divider (prescale)
    // ------------------------------------------------------------
    logic [15:0] prescale_cnt;
    logic        scl_int;          // internal SCL generator (0 = low, 1 = high)
    logic        scl_int_last;
    logic        scl_rising;
    logic        scl_falling;

    // P = PRER + 1  (minimum 3 guaranteed by host)
    logic [15:0] prescale_val;
    assign prescale_val = prer + 16'd1;

    // counter driven only while a transaction is active (BUSY)
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= 16'd0;
            scl_int      <= 1'b1; // idle bus high
        end else if (sr.busy) begin
            if (prescale_cnt == 16'd0) begin
                prescale_cnt <= prescale_val - 16'd1;
                scl_int      <= ~scl_int;
            end else begin
                prescale_cnt <= prescale_cnt - 16'd1;
            end
        end else begin
            // bus idle – keep high, counter frozen
            scl_int <= 1'b1;
        end
    end

    // edge detection
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_int_last <= 1'b1;
        end else begin
            scl_int_last <= scl_int;
        end
    end
    assign scl_rising  = (scl_int_last == 1'b0) && (scl_int == 1'b1);
    assign scl_falling = (scl_int_last == 1'b1) && (scl_int == 1'b0);

    // ------------------------------------------------------------
    // I2C state machine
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
    state_t      state, next_state;

    // counters
    logic [2:0]  bit_cnt;   // 0..7 for bits
    logic [7:0]  shift_reg; // transmit/receive shift register

    // Command latch (valid when a new command is accepted)
    logic        cmd_pending;
    cmd_t        cur_cmd;

    // ----------------------------------------------------------------
    // Command acceptance
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_pending <= 1'b0;
            cur_cmd     <= '{default:0};
        end else if (!sr.busy && (cr_cmd.sta || cr_cmd.sto || cr_cmd.rd || cr_cmd.wr) && ctr[7]) begin
            // EN must be set, command accepted only when not BUSY
            cur_cmd     <= cr_cmd;
            cmd_pending <= 1'b1;
        end else if (cr_cmd.iack) begin
            // clear IF (interrupt flag) on IACK
            sr.iflag <= 1'b0;
        end
    end

    // ----------------------------------------------------------------
    // State transition logic
    // ----------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: begin
                if (cmd_pending) begin
                    if (cur_cmd.sta)    next_state = S_START;
                    else if (cur_cmd.sto) next_state = S_STOP;
                    else if (cur_cmd.wr)  next_state = S_WR_BIT;
                    else if (cur_cmd.rd)  next_state = S_RD_BIT;
                end
            end
            S_START: begin
                if (scl_rising) next_state = S_WR_BIT; // after start, begin data phase (could be read/write)
            end
            S_WR_BIT: begin
                if (bit_cnt == 3'd7 && scl_falling) next_state = S_WR_ACK;
            end
            S_WR_ACK: begin
                if (scl_rising) next_state = (cur_cmd.sto) ? S_STOP : S_DONE;
            end
            S_RD_BIT: begin
                if (bit_cnt == 3'd7 && scl_falling) next_state = S_RD_ACK;
            end
            S_RD_ACK: begin
                if (scl_rising) next_state = (cur_cmd.sto) ? S_STOP : S_DONE;
            end
            S_STOP: begin
                if (scl_rising) next_state = S_DONE;
            end
            S_DONE: begin
                next_state = S_IDLE;
            end
            default: next_state = S_IDLE;
        endcase
    end

    // ----------------------------------------------------------------
    // State register
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
        end else begin
            state   <= next_state;
        end
    end

    // ----------------------------------------------------------------
    // Bit counter and shift register handling
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
        end else begin
            case (state)
                S_WR_BIT, S_RD_BIT: begin
                    if (scl_falling) begin
                        if (bit_cnt < 3'd7)
                            bit_cnt <= bit_cnt + 3'd1;
                    end
                end
                S_START, S_STOP, S_DONE, S_IDLE: begin
                    bit_cnt <= 3'd0;
                end
                default: ;
            endcase

            // load shift register at start of a write
            if (state == S_WR_BIT && scl_falling && bit_cnt == 3'd0) begin
                shift_reg <= txr;
            end

            // load shift register at start of a read
            if (state == S_RD_BIT && scl_falling && bit_cnt == 3'd0) begin
                shift_reg <= 8'd0;
            end
        end
    end

    // ----------------------------------------------------------------
    // Output drivers for SCL and SDA (open‑drain)
    // ----------------------------------------------------------------
    // Default release
    always_comb begin
        scl_o = 1'b1;
        sda_o = 1'b1;
    end

    // drive SCL low when internal generator says low and we are BUSY
    assign scl_o = (sr.busy && scl_int == 1'b0) ? 1'b0 : 1'b1;

    // SDA driving depends on current state and bit position
    always_comb begin
        // default release
        sda_o = 1'b1;
        if (sr.busy) begin
            unique case (state)
                S_START: begin
                    // generate START while SCL is high: pull SDA low
                    if (scl_int == 1'b1) sda_o = 1'b0;
                end
                S_WR_BIT: begin
                    // transmit bits on falling edge; hold value through low phase
                    if (scl_falling) begin
                        sda_o = shift_reg[7 - bit_cnt] ? 1'b1 : 1'b0;
                    end else if (scl_int == 1'b0) begin
                        // keep same value during low phase
                        sda_o = shift_reg[7 - bit_cnt] ? 1'b1 : 1'b0;
                    end
                end
                S_WR_ACK: begin
                    // release SDA to sample ACK from slave
                    sda_o = 1'b1;
                end
                S_RD_BIT: begin
                    // release SDA so slave can drive
                    sda_o = 1'b1;
                end
                S_RD_ACK: begin
                    // generate ACK/NACK after read according to command ACK bit
                    if (scl_falling) begin
                        sda_o = cur_cmd.ack ? 1'b1 : 1'b0; // ACK=0 -> drive low, NACK=1 -> release
                    end else if (scl_int == 1'b0) begin
                        sda_o = cur_cmd.ack ? 1'b1 : 1'b0;
                    end
                end
                S_STOP: begin
                    // while SCL low keep SDA low, then release after SCL rises
                    if (scl_int == 1'b0) sda_o = 1'b0;
                    else sda_o = 1'b1;
                end
                default: sda_o = 1'b1;
            endcase
        end
    end

    // ----------------------------------------------------------------
    // Capture received data bits (read) and ACK bit (write)
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxr    <= 8'd0;
            sr.rxack <= 1'b1; // idle value (no ack)
        end else begin
            // sample data on rising edge of internal SCL when receiving
            if (sr.busy && scl_rising) begin
                if (state == S_RD_BIT) begin
                    // shift in received bit
                    rxr <= {rxr[6:0], sda_i};
                end else if (state == S_WR_ACK) begin
                    // capture ACK from slave (0 = ACKed)
                    sr.rxack <= sda_i; // 0 means slave ACK
                end
            end
        end
    end

    // ----------------------------------------------------------------
    // Status flags
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sr.busy   <= 1'b0;
            sr.tip    <= 1'b0;
            sr.iflag  <= 1'b0;
            sr.al     <= 1'b0;
        end else begin
            // BUSY: from first START until STOP
            if (state == S_START && scl_int == 1'b1)
                sr.busy <= 1'b1;
            if (state == S_STOP && scl_rising)
                sr.busy <= 1'b0;

            // TIP: active while a read/write command is in progress
            if (state == S_WR_BIT || state == S_RD_BIT)
                sr.tip <= 1'b1;
            if (state == S_DONE)
                sr.tip <= 1'b0;

            // IF: set when command completes (S_DONE) or arbitration lost (not implemented)
            if (state == S_DONE)
                sr.iflag <= 1'b1;

            // AL: not implemented – stay cleared
            sr.al <= 1'b0;
        end
    end

    // ----------------------------------------------------------------
    // Command acceptance clears pending flag and starts transaction
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_pending <= 1'b0;
        end else if (cmd_pending && state == S_IDLE) begin
            // latch command into state machine and clear pending
            cmd_pending <= 1'b0;
        end
    end

endmodule
