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
    logic [7:0] prer_low, prer_high;
    logic [7:0] txr, rxr;
    logic       EN, IEN;
    logic [7:0] cr_reg;

    // Reset values
    localparam [7:0] PRER_RESET = 8'hFF;
    localparam       EN_RESET   = 1'b0;
    localparam       IEN_RESET  = 1'b0;
    localparam [7:0] CTR_RESET  = 8'h00;
    localparam [7:0] SR_RESET   = 8'h00;

    // ------------------------------------------------------------
    // Simple bus interface (read/write registers)
    // ------------------------------------------------------------
    logic access;
    assign access = cyc_i && stb_i;

    // One-cycle acknowledge
    always_ff @(posedge clk) begin
        if (rst)        ack_o <= 1'b0;
        else            ack_o <= access;
    end

    // Register read data
    always_comb begin
        dat_o = 8'h00;
        if (!we_i && access) begin
            unique case (adr_i)
                3'd0:   dat_o = prer_low;
                3'd1:   dat_o = prer_high;
                3'd2:   dat_o = {6'b0, IEN, EN};
                3'd3:   dat_o = rxr;
                3'd4:   dat_o = {RxACK, BUSY, AL, 3'b0, TIP, IF};
                default:dat_o = 8'h00;
            endcase
        end
    end

    // Register write handling
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_low <= PRER_RESET;
            prer_high<= PRER_RESET;
            EN       <= EN_RESET;
            IEN      <= IEN_RESET;
            txr      <= 8'h00;
            cr_reg   <= 8'h00;
        end else if (we_i && access) begin
            unique case (adr_i)
                3'd0:   prer_low <= dat_i;
                3'd1:   prer_high<= dat_i;
                3'd2: begin
                    EN  <= dat_i[7];
                    IEN <= dat_i[6];
                end
                3'd3:   txr <= dat_i;
                3'd4:   cr_reg <= dat_i; // command register write
                default: ; // ignore
            endcase
        end
    end

    // ------------------------------------------------------------
    // Command decoding and control bits
    // ------------------------------------------------------------
    typedef struct packed {
        logic STA;
        logic STO;
        logic RD;
        logic WR;
        logic ACK;
        logic IACK;
    } cmd_t;

    cmd_t cur_cmd, nxt_cmd;

    assign nxt_cmd = '{ STA:cr_reg[7], STO:cr_reg[6], RD:cr_reg[5],
                       WR:cr_reg[4], ACK:cr_reg[3], IACK:cr_reg[0] };

    // ------------------------------------------------------------
    // Status bits
    // ------------------------------------------------------------
    logic RxACK, BUSY, AL, TIP, IF;

    // ------------------------------------------------------------
    // Simple prescaler – generates an internal SCL toggle
    // ------------------------------------------------------------
    logic [15:0] prescale;
    assign prescale = {prer_high,prer_low};

    // internal SCL phase: 0 = low, 1 = high
    logic        scl_int, scl_int_prev;
    logic [15:0] scl_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_int       <= 1'b1;
            scl_int_prev  <= 1'b1;
            scl_cnt       <= 16'd0;
        end else if (EN) begin
            scl_int_prev <= scl_int;
            if (scl_cnt == 16'd0) begin
                scl_cnt <= prescale;
                scl_int <= ~scl_int;
            end else begin
                scl_cnt <= scl_cnt - 16'd1;
            end
        end else begin
            // core disabled – keep lines released
            scl_int       <= 1'b1;
            scl_int_prev  <= 1'b1;
            scl_cnt       <= prescale;
        end
    end

    // edges of internal SCL
    logic scl_rising, scl_falling;
    assign scl_rising  = ( scl_int & ~scl_int_prev );
    assign scl_falling = ( ~scl_int & scl_int_prev );

    // ------------------------------------------------------------
    // State machine for I2C command execution
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        SM_IDLE,
        SM_START,
        SM_TX_BIT,
        SM_TX_ACK,
        SM_RX_BIT,
        SM_RX_ACK,
        SM_STOP,
        SM_DONE
    } sm_t;

    sm_t state, next_state;
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // 0‑7

    // State transition
    always_comb begin
        next_state = state;
        case (state)
            SM_IDLE: begin
                if (EN && (cur_cmd.WR || cur_cmd.RD || cur_cmd.STO)) begin
                    if (cur_cmd.STA)
                        next_state = SM_START;
                    else if (cur_cmd.WR)
                        next_state = SM_TX_BIT;
                    else if (cur_cmd.RD)
                        next_state = SM_RX_BIT;
                    else
                        next_state = SM_STOP; // STO alone
                end
            end
            SM_START: begin
                // after one high phase generate start, then move on next falling edge
                if (scl_falling) begin
                    if (cur_cmd.WR)    next_state = SM_TX_BIT;
                    else if (cur_cmd.RD) next_state = SM_RX_BIT;
                    else                next_state = SM_STOP;
                end
            end
            SM_TX_BIT: begin
                if (scl_falling) begin
                    // prepare next data bit (nothing to do here)
                end else if (scl_rising) begin
                    if (bit_cnt == 3'd7)    next_state = SM_TX_ACK;
                    else                    next_state = SM_TX_BIT;
                end
            end
            SM_TX_ACK: begin
                if (scl_rising) begin
                    // capture ack (handled elsewhere)
                    if (cur_cmd.STO)   next_state = SM_STOP;
                    else               next_state = SM_DONE;
                end
            end
            SM_RX_BIT: begin
                if (scl_rising) begin
                    if (bit_cnt == 3'd7)    next_state = SM_RX_ACK;
                    else                    next_state = SM_RX_BIT;
                end
            end
            SM_RX_ACK: begin
                if (scl_falling) begin
                    // drive ACK/NACK during low phase (handled elsewhere)
                end else if (scl_rising) begin
                    if (cur_cmd.STO)   next_state = SM_STOP;
                    else               next_state = SM_DONE;
                end
            end
            SM_STOP: begin
                if (scl_falling) begin
                    next_state = SM_DONE;
                end
            end
            SM_DONE: begin
                next_state = SM_IDLE;
            end
            default: next_state = SM_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Sequential part of the state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= SM_IDLE;
            cur_cmd     <= '{default:0};
            shift_reg   <= 8'h00;
            bit_cnt     <= 3'd0;
            RxACK       <= 1'b0;
            BUSY        <= 1'b0;
            AL          <= 1'b0;
            TIP         <= 1'b0;
            IF          <= 1'b0;
        end else begin
            // command latch (on write to CR)
            if (we_i && access && (adr_i == 3'd4)) begin
                cur_cmd <= nxt_cmd;
                // IACK clears interrupt flag
                if (nxt_cmd.IACK) IF <= 1'b0;
                // Start of a new command clears arbitration flag if STA set
                if (nxt_cmd.STA) AL <= 1'b0;
                // TIP asserted when a command with WR/RD/STO is accepted
                if (nxt_cmd.WR || nxt_cmd.RD || nxt_cmd.STO) begin
                    TIP <= 1'b1;
                end
            end

            // state register
            state <= next_state;

            // Bit counter handling
            if (state == SM_TX_BIT || state == SM_RX_BIT) begin
                if (scl_rising) bit_cnt <= bit_cnt + 3'd1;
            end else begin
                bit_cnt <= 3'd0;
            end

            // Load shift register for TX
            if (state == SM_IDLE && (cur_cmd.WR)) begin
                shift_reg <= txr;
            end

            // TX: drive data on low phase
            // (handled in combinational output section)

            // RX: capture data on rising edge
            if (state == SM_RX_BIT && scl_rising) begin
                shift_reg[7-bit_cnt] <= sda_i;
            end

            // TX ACK capture
            if (state == SM_TX_ACK && scl_rising) begin
                RxACK <= sda_i; // 0 = ACK from slave, 1 = NACK
            end

            // After DONE: update status bits
            if (state == SM_DONE) begin
                IF  <= 1'b1;                     // command completed
                TIP <= 1'b0;
                if (cur_cmd.RD) rxr <= shift_reg;
                // BUSY handling – cleared only after a STOP
                if (cur_cmd.STO) BUSY <= 1'b0;
                else             BUSY <= 1'b1;   // hold busy if no STOP
            end

            // BUSY set when a START condition occurs
            if (state == SM_START && cur_cmd.STA) BUSY <= 1'b1;

            // Arbitration loss detection
            // Lost if we released SDA (intend a '1') but bus is low while SCL high
            if (scl_int && sda_i == 1'b0 && sda_o == 1'b1) begin
                AL   <= 1'b1;
                IF   <= 1'b1;
                TIP  <= 1'b0;
                BUSY <= 1'b0;
                state <= SM_IDLE;
            end
        end
    end

    // ------------------------------------------------------------
    // Output driver logic (open‑drain)
    // ------------------------------------------------------------
    logic drive_scl_low, drive_sda_low;

    // Default – release lines
    always_comb begin
        drive_scl_low = 1'b0;
        drive_sda_low = 1'b0;

        // SCL handling: drive low during internal low phase
        if (scl_int == 1'b0) drive_scl_low = 1'b1;
        else                 drive_scl_low = 1'b0; // release

        // SDA handling per state
        case (state)
            SM_START: begin
                // start condition – pull SDA low while SCL high
                if (scl_int) drive_sda_low = 1'b1;
            end
            SM_TX_BIT: begin
                // drive data bit during low phase
                if (scl_int == 1'b0) begin
                    drive_sda_low = ~shift_reg[7-bit_cnt]; // 0 -> pull low, 1 -> release
                end else begin
                    drive_sda_low = 1'b0; // release during high
                end
            end
            SM_TX_ACK: begin
                // release SDA to sample ACK
                drive_sda_low = 1'b0;
            end
            SM_RX_BIT: begin
                // master is receiver – always release SDA
                drive_sda_low = 1'b0;
            end
            SM_RX_ACK: begin
                // master sends ACK/NACK in 9th clock
                if (scl_int == 1'b0) begin
                    // ACK bit: 0 = pull low, 1 = release
                    drive_sda_low = cur_cmd.ACK ? 1'b0 : 1'b1; // if ACK==0 -> NACK (release), else ACK (pull low)
                end else begin
                    drive_sda_low = 1'b0;
                end
            end
            SM_STOP: begin
                // stop condition – release SDA while SCL high
                if (scl_int) drive_sda_low = 1'b0; // ensure released (high)
            end
            default: begin
                drive_sda_low = 1'b0;
            end
        endcase
    end

    assign scl_o = drive_scl_low ? 1'b0 : 1'b1;
    assign sda_o = drive_sda_low ? 1'b0 : 1'b1;

    // ------------------------------------------------------------
    // Interrupt output (up to 2‑cycle latency acceptable)
    // ------------------------------------------------------------
    logic inta_reg;
    always_ff @(posedge clk) begin
        if (rst) inta_reg <= 1'b0;
        else     inta_reg <= IF && IEN;
    end
    assign inta_o = inta_reg;

endmodule
