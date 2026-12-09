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
    // ------------------------------------------------------------
    // Register block
    // ------------------------------------------------------------
    // Prescale register (16‑bit)
    logic [15:0] prer;
    // Control register
    logic [7:0] ctr;
    // Transmit / Receive registers
    logic [7:0] txr, rxr;
    // Status register (read only)
    logic [7:0] sr;

    // ------------------------------------------------------------
    // Register address decode
    // ------------------------------------------------------------
    localparam ADR_PRER_LO = 3'd0;
    localparam ADR_PRER_HI = 3'd1;
    localparam ADR_CTR     = 3'd2;
    localparam ADR_TXR_RXR = 3'd3;
    localparam ADR_CR_SR   = 3'd4;

    // ------------------------------------------------------------
    // Write logic
    // ------------------------------------------------------------
    logic        reg_write;
    logic        reg_read;
    logic [7:0]  reg_rdata;

    assign reg_write = cyc_i && stb_i && we_i;
    assign reg_read  = cyc_i && stb_i && !we_i;

    // latch write data
    always_ff @(posedge clk) begin
        if (rst) begin
            prer   <= 16'h00FF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            sr[7:0] <= 8'h00;   // RxACK, BUSY, AL, 0,0,0, TIP, IF
        end else if (reg_write) begin
            unique case (adr_i)
                ADR_PRER_LO: prer[7:0]  <= dat_i;
                ADR_PRER_HI: prer[15:8] <= dat_i;
                ADR_CTR:     ctr       <= dat_i & 8'hC0; // only EN and IEN
                ADR_TXR_RXR: txr       <= dat_i;        // write only
                ADR_CR_SR: begin
                    // command register write handling (see command FSM)
                    cr_cmd_reg <= dat_i;
                end
                default: ;
            endcase
        end
    end

    // read data multiplex
    always_comb begin
        case (adr_i)
            ADR_PRER_LO: reg_rdata = prer[7:0];
            ADR_PRER_HI: reg_rdata = prer[15:8];
            ADR_CTR:     reg_rdata = ctr;
            ADR_TXR_RXR: reg_rdata = (we_i) ? 8'h00 : rxr;
            ADR_CR_SR:   reg_rdata = sr;
            default:     reg_rdata = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // Bus acknowledge logic (single‑cycle pulse)
    // ------------------------------------------------------------
    logic ack_d;
    assign ack_o = ack_d;

    always_ff @(posedge clk) begin
        if (rst)
            ack_d <= 1'b0;
        else
            ack_d <= (cyc_i && stb_i && !ack_d); // raise for one cycle
    end

    // output data
    assign dat_o = reg_rdata;

    // ------------------------------------------------------------
    // Interrupt request
    // ------------------------------------------------------------
    assign inta_o = (sr[0] && ctr[6]); // IF && IEN

    // ------------------------------------------------------------
    // Command register handling
    // ------------------------------------------------------------
    // CR bits
    localparam CR_STA   = 7;
    localparam CR_STO   = 6;
    localparam CR_RD    = 5;
    localparam CR_WR    = 4;
    localparam CR_ACK   = 3;
    localparam CR_IACK  = 0;

    // status bits indices
    localparam SR_RxACK = 7;
    localparam SR_BUSY  = 6;
    localparam SR_AL    = 5;
    //    SR[4:2] = 0
    localparam SR_TIP   = 1;
    localparam SR_IF    = 0;

    // Command latch
    logic [7:0] cr_cmd_reg;
    logic       cmd_pending;      // command waiting to start
    logic       cur_sta, cur_sto, cur_rd, cur_wr, cur_ack, cur_iack;

    // command start detection (EN must be high)
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_pending <= 1'b0;
            cur_sta <= 1'b0; cur_sto <= 1'b0; cur_rd <= 1'b0;
            cur_wr <= 1'b0; cur_ack <= 1'b0; cur_iack <= 1'b0;
        end else if (reg_write && adr_i == ADR_CR_SR) begin
            // latch command bits
            cur_sta   <= cr_cmd_reg[CR_STA];
            cur_sto   <= cr_cmd_reg[CR_STO];
            cur_rd    <= cr_cmd_reg[CR_RD];
            cur_wr    <= cr_cmd_reg[CR_WR];
            cur_ack   <= cr_cmd_reg[CR_ACK];
            cur_iack  <= cr_cmd_reg[CR_IACK];
            cmd_pending <= (cr_cmd_reg[CR_STA] | cr_cmd_reg[CR_STO] |
                            cr_cmd_reg[CR_RD]  | cr_cmd_reg[CR_WR]) && ctr[7];
        end else if (cmd_pending && fsm_state == IDLE) begin
            // command started, clear pending flag
            cmd_pending <= 1'b0;
        end
    end

    // IACK handling – clear IF
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[SR_IF] <= 1'b0;
        end else if (cur_iack && !ctr[7]) begin
            sr[SR_IF] <= 1'b0;
        end else if (cur_iack && ctr[7]) begin
            sr[SR_IF] <= 1'b0;
        end
    end

    // ------------------------------------------------------------
    // Bus monitor (detect START / STOP / arbitration loss)
    // ------------------------------------------------------------
    logic sda_i_d, scl_i_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_i_d <= 1'b1;
            scl_i_d <= 1'b1;
        end else begin
            sda_i_d <= sda_i;
            scl_i_d <= scl_i;
        end
    end

    // Detect external START condition
    wire start_cond = (scl_i && scl_i_d && sda_i_d && !sda_i);
    // Detect external STOP condition
    wire stop_cond  = (scl_i && scl_i_d && !sda_i_d && sda_i);

    // Update BUSY bit
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[SR_BUSY] <= 1'b0;
        end else begin
            if (start_cond) sr[SR_BUSY] <= 1'b1;
            if (stop_cond)  sr[SR_BUSY] <= 1'b0;
        end
    end

    // ------------------------------------------------------------
    // SCL generation (open‑drain)
    // ------------------------------------------------------------
    logic [15:0] prescale_cnt;
    logic        scl_internal; // 1 = high (released), 0 = low (pulled)
    logic        scl_tick;     // pulses each edge

    // prescale counter
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt   <= 16'd0;
            scl_internal   <= 1'b1;
            scl_tick       <= 1'b0;
        end else begin
            if (prescale_cnt == 16'd0) begin
                prescale_cnt <= prer + 16'd1; // P = PRER+1
                scl_internal <= ~scl_internal; // toggle
                scl_tick     <= 1'b1;
            end else begin
                // clock stretching: hold high phase until scl_i goes high
                if (scl_internal && (scl_i == 1'b0)) begin
                    // stretch – keep counter frozen
                    prescale_cnt <= prescale_cnt;
                end else begin
                    prescale_cnt <= prescale_cnt - 16'd1;
                end
                scl_tick <= 1'b0;
            end
        end
    end

    // drive scl_o (open‑drain)
    assign scl_o = (scl_internal) ? 1'b1 : 1'b0; // release when high

    // ------------------------------------------------------------
    // I2C master state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        IDLE,
        START,
        ADDR,        // not used – master writes only data bytes
        SEND_BYTE,
        SEND_ACKBIT,
        RECV_BYTE,
        SEND_ACK_NACK,
        STOP,
        ARBITRATION_LOST,
        WAIT_RELEASE   // wait a few cycles after arbitration loss
    } fsm_t;

    fsm_t fsm_state, fsm_next;
    logic [2:0] bit_cnt;           // counts bits 7..0
    logic [7:0] shift_reg;         // transmit/receive buffer
    logic       arbitration_lost;

    // default assignments
    always_comb begin
        fsm_next = fsm_state;
        case (fsm_state)
            IDLE: begin
                if (cmd_pending) begin
                    if (cur_sta) fsm_next = START;
                    else        fsm_next = SEND_BYTE; // if only WR/RD without STA (rare)
                end
            end
            START: begin
                if (scl_tick) fsm_next = (cur_wr) ? SEND_BYTE :
                                          (cur_rd) ? RECV_BYTE :
                                          (cur_sto) ? STOP : IDLE;
            end
            SEND_BYTE: begin
                if (scl_tick && (bit_cnt == 3'd7) && scl_internal) // after 8 bits
                    fsm_next = SEND_ACKBIT;
            end
            SEND_ACKBIT: begin
                if (scl_tick) fsm_next = (cur_sto) ? STOP : IDLE;
            end
            RECV_BYTE: begin
                if (scl_tick && (bit_cnt == 3'd7) && scl_internal) // after 8 bits
                    fsm_next = SEND_ACK_NACK;
            end
            SEND_ACK_NACK: begin
                if (scl_tick) fsm_next = (cur_sto) ? STOP : IDLE;
            end
            STOP: begin
                if (scl_tick) fsm_next = IDLE;
            end
            ARBITRATION_LOST: fsm_next = WAIT_RELEASE;
            WAIT_RELEASE: begin
                if (scl_tick) fsm_next = IDLE;
            end
            default: fsm_next = IDLE;
        endcase
    end

    // state registers
    always_ff @(posedge clk) begin
        if (rst) begin
            fsm_state  <= IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            sda_o      <= 1'b1; // released
            sr[SR_TIP] <= 1'b0;
            sr[SR_RxACK] <= 1'b0;
            sr[SR_AL]  <= 1'b0;
            sr[SR_IF]  <= 1'b0;
            arbitration_lost <= 1'b0;
        end else begin
            fsm_state <= fsm_next;

            // TIP flag
            if (fsm_state == IDLE && (cur_wr || cur_rd))
                sr[SR_TIP] <= 1'b1;
            else if (fsm_state == SEND_ACKBIT || fsm_state == SEND_ACK_NACK ||
                     fsm_state == STOP || fsm_state == ARBITRATION_LOST)
                sr[SR_TIP] <= 1'b0;

            // command start
            if (fsm_state == IDLE && cmd_pending) begin
                // set BUSY (already set by external start detection)
                sr[SR_BUSY] <= 1'b1;
                // clear AL on new STA
                if (cur_sta) sr[SR_AL] <= 1'b0;
            end

            // Bit counter handling
            if (scl_tick && (fsm_state == SEND_BYTE || fsm_state == RECV_BYTE)) begin
                if (bit_cnt == 3'd7) bit_cnt <= 3'd0;
                else                 bit_cnt <= bit_cnt + 3'd1;
            end

            // Load shift registers
            if (fsm_state == IDLE && (cur_wr || cur_rd)) begin
                if (cur_wr) begin
                    shift_reg <= txr;
                end else begin
                    shift_reg <= 8'd0; // dummy
                end
                bit_cnt <= 3'd0;
            end

            // Transmit logic (output data)
            if (fsm_state == SEND_BYTE) begin
                // data changes while SCL low
                if (!scl_internal) begin
                    sda_o <= shift_reg[7 - bit_cnt];
                end
                // after 8th bit, release line for ACK
                if (scl_tick && (bit_cnt == 3'd7) && scl_internal) begin
                    sda_o <= 1'b1; // release
                end
            end

            // Receive logic (sample data)
            if (fsm_state == RECV_BYTE) begin
                // sample on rising edge of SCL (when scl_internal becomes high)
                if (scl_tick && scl_internal) begin
                    shift_reg[7 - bit_cnt] <= sda_i;
                end
                // after 8 bits, store in RXR
                if (scl_tick && (bit_cnt == 3'd7) && scl_internal) begin
                    rxr <= shift_reg;
                end
            end

            // ACK bit handling after write
            if (fsm_state == SEND_ACKBIT) begin
                // sample slave ACK during 9th pulse (SCL high)
                if (scl_tick && scl_internal) begin
                    sr[SR_RxACK] <= ~sda_i; // 0 = ACK from slave, 1 = NACK → store inverse for spec
                end
                // after ACK bit, optionally generate STOP
                if (scl_tick && cur_sto) begin
                    // fall through to STOP state
                end
            end

            // ACK/NACK after read
            if (fsm_state == SEND_ACK_NACK) begin
                // drive ACK/NACK during 9th pulse
                if (!scl_internal) begin
                    // during low phase before 9th pulse, set SDA accordingly
                    sda_o <= (cur_ack) ? 1'b1 : 1'b0; // ACK=0 pulls low, ACK=1 releases
                end
                // after 9th pulse, release
                if (scl_tick && scl_internal) begin
                    sda_o <= 1'b1;
                end
                // set RxACK flag (not used for read)
            end

            // START condition generation
            if (fsm_state == START) begin
                // Ensure both lines high then pull SDA low while SCL high
                if (scl_internal) begin
                    sda_o <= 1'b0; // pull low -> start
                end
                // after one tick, release SDA (if repeated start will be handled by next command)
            end

            // STOP condition generation
            if (fsm_state == STOP) begin
                // During low phase, ensure SDA low
                if (!scl_internal) begin
                    sda_o <= 1'b0;
                end else begin
                    // when SCL high, release SDA to generate STOP
                    sda_o <= 1'b1;
                end
            end

            // Arbitration loss detection
            if ((fsm_state == SEND_BYTE || fsm_state == SEND_ACK_NACK) &&
                scl_internal && (sda_o == 1'b1) && (sda_i == 1'b0)) begin
                // we tried to send 1 but bus is 0 while SCL high
                arbitration_lost <= 1'b1;
            end

            // External STOP seen during a command -> arbitration loss
            if (stop_cond && (fsm_state != STOP) && (fsm_state != IDLE) && !arbitration_lost) begin
                arbitration_lost <= 1'b1;
            end

            // Arbitration loss handling
            if (arbitration_lost) begin
                fsm_state <= ARBITRATION_LOST;
                sr[SR_AL] <= 1'b1;
                sr[SR_IF] <= 1'b1;
                sr[SR_TIP] <= 1'b0;
                // release both lines within 4 cycles (handled by WAIT_RELEASE)
                sda_o <= 1'b1;
                scl_o <= 1'b1;
            end

            // Release after arbitration loss
            if (fsm_state == WAIT_RELEASE) begin
                // stay released, after a few ticks go back to IDLE
                // (handled by state transition)
                arbitration_lost <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Miscellaneous
    // ------------------------------------------------------------
    // Ensure open‑drain outputs are released when not driven
    // (already enforced by assigning 1'b1 to release)

endmodule
