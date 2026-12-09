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
    // -------------------------------------------------------------
    //  Register file
    // -------------------------------------------------------------
    logic [15:0] prer;          // prescale register (PRER)
    logic [7:0]  ctr;           // control register (CTR)
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register
    logic [7:0]  cr;            // command register (latched on write)

    // -------------------------------------------------------------
    //  Status register bits (SR)
    // -------------------------------------------------------------
    typedef struct packed {
        logic rx_ack;   // bit7
        logic busy;     // bit6
        logic al;       // bit5
        logic [2:0] rsv; // bits4:2 (read as 0)
        logic tip;      // bit1
        logic iflag;    // bit0
    } sr_t;
    sr_t sr, sr_next;

    // -------------------------------------------------------------
    //  Internal command decode
    // -------------------------------------------------------------
    logic start_cmd, stop_cmd, wr_cmd, rd_cmd, ack_bit, iack_cmd;
    assign start_cmd = cr[7];
    assign stop_cmd  = cr[6];
    assign rd_cmd    = cr[5];
    assign wr_cmd    = cr[4];
    assign ack_bit   = cr[3];
    assign iack_cmd  = cr[0];

    // -------------------------------------------------------------
    //  Bus‑access handling – one‑cycle acknowledge
    // -------------------------------------------------------------
    logic ack_pending;
    assign ack_o = (cyc_i && stb_i && !ack_pending);
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_pending <= 1'b0;
        end else begin
            // clear pending when request is absent
            if (!cyc_i || !stb_i) ack_pending <= 1'b0;
            // set pending when a new request is seen
            if (cyc_i && stb_i && !ack_pending) ack_pending <= 1'b1;
        end
    end

    // -------------------------------------------------------------
    //  Register read data
    // -------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        if (cyc_i && stb_i && !we_i) begin
            case (adr_i)
                3'd0: dat_o = prer[7:0];
                3'd1: dat_o = prer[15:8];
                3'd2: dat_o = ctr;
                3'd3: dat_o = rxr;
                3'd4: dat_o = {sr.iflag, sr.tip, sr.rsv, sr.al, sr.busy, sr.rx_ack};
                default: dat_o = 8'h00;
            endcase
        end
    end

    // -------------------------------------------------------------
    //  Register write side
    // -------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer      <= 16'hFFFF;
            ctr       <= 8'h00;
            txr       <= 8'h00;
            cr        <= 8'h00;
            sr        <= '{default:0};
        end else begin
            // default: keep status bits unchanged
            sr <= sr_next;

            if (cyc_i && stb_i && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: ctr         <= dat_i;                 // EN is bit7, IEN bit6
                    3'd3: txr         <= dat_i;                 // transmit register
                    3'd4: begin
                        cr <= dat_i;                           // latch command
                        // IACK handling – clears IF flag
                        if (dat_i[0]) sr.iflag <= 1'b0;
                    end
                    default: ; // unused addresses
                endcase
            end
        end
    end

    // -------------------------------------------------------------
    //  Command start detection
    // -------------------------------------------------------------
    logic cmd_start;
    assign cmd_start = (cyc_i && stb_i && we_i && (adr_i == 3'd4) && cr[7] && ctr[7]);

    // -------------------------------------------------------------
    //  Internal prescale (P = PRER + 1)
    // -------------------------------------------------------------
    logic [15:0] p_val;
    assign p_val = prer + 16'd1;

    // -------------------------------------------------------------
    //  I²C clock generator (internal) – active only while a command
    //  is in progress (TIP = 1).  The generator toggles every P cycles.
    // -------------------------------------------------------------
    typedef enum logic [1:0] {CLK_IDLE, CLK_LOW, CLK_HIGH} clk_state_t;
    clk_state_t clk_state, clk_state_next;
    logic [15:0] clk_cnt, clk_cnt_next;

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_state <= CLK_IDLE;
            clk_cnt   <= 16'd0;
        end else begin
            clk_state <= clk_state_next;
            clk_cnt   <= clk_cnt_next;
        end
    end

    always_comb begin
        // defaults
        clk_state_next = clk_state;
        clk_cnt_next   = clk_cnt;

        if (sr.tip) begin               // command active – run clock generator
            if (clk_cnt == p_val-1) begin
                clk_cnt_next = 16'd0;
                // toggle low ↔ high
                case (clk_state)
                    CLK_LOW:  clk_state_next = CLK_HIGH;
                    CLK_HIGH: clk_state_next = CLK_LOW;
                    default:  clk_state_next = CLK_LOW;
                endcase
            end else begin
                clk_cnt_next = clk_cnt + 1;
            end
        end else begin
            // idle – keep high (released)
            clk_state_next = CLK_IDLE;
            clk_cnt_next   = 16'd0;
        end
    end

    // -------------------------------------------------------------
    //  Driver outputs for scl_o (open‑drain)
    // -------------------------------------------------------------
    always_comb begin
        case (clk_state)
            CLK_LOW:  scl_o = 1'b0; // pull low
            CLK_HIGH: scl_o = 1'b1; // release
            default:  scl_o = 1'b1; // idle – released
        endcase
    end

    // -------------------------------------------------------------
    //  Command state machine
    // -------------------------------------------------------------
    typedef enum logic [3:0] {
        IDLE,
        GEN_START,
        REPEAT_START,
        WRITE_BIT,
        WRITE_ACK,
        READ_BIT,
        READ_ACK,
        GEN_STOP,
        DONE
    } cmd_state_t;

    cmd_state_t cmd_state, cmd_state_next;
    logic [2:0] bit_cnt, bit_cnt_next;        // 0‑7 for data bits, 8 for ACK phase
    logic       tx_bit;                     // current bit to drive
    logic       rx_bit;                     // sampled data bit
    logic       rx_ack;                     // sampled ack after write
    logic       start_condition_seen;
    logic       stop_condition_seen;

    // -----------------------------------------------------------------
    //  Sequential part
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_state        <= IDLE;
            bit_cnt          <= 3'd0;
            tx_bit           <= 1'b1;
            rx_bit           <= 1'b0;
            rx_ack           <= 1'b1;
            start_condition_seen <= 1'b0;
            stop_condition_seen  <= 1'b0;
        end else begin
            cmd_state <= cmd_state_next;
            bit_cnt   <= bit_cnt_next;
            tx_bit    <= tx_bit;   // will be updated in combinational block
            rx_bit    <= rx_bit;
            rx_ack    <= rx_ack;
            start_condition_seen <= start_condition_seen;
            stop_condition_seen  <= stop_condition_seen;
        end
    end

    // -----------------------------------------------------------------
    //  Combinational command processing
    // -----------------------------------------------------------------
    always_comb begin
        // default next values
        cmd_state_next = cmd_state;
        bit_cnt_next   = bit_cnt;
        sr_next        = sr;          // keep status unless changed
        sda_o          = 1'b1;        // released by default
        tx_bit         = 1'b1;
        // status defaults
        sr_next.busy   = sr.busy;     // unchanged unless commanded

        // -------------------------------------------------------------
        //  High‑level command start detection (only when EN=1)
        // -------------------------------------------------------------
        if (cmd_start && !sr.tip) begin
            // start a new command
            sr_next.tip   = 1'b1;
            sr_next.iflag = 1'b0; // IF cleared on new command start
            sr_next.al    = 1'b0; // clear arbitration flag on new START
            // decide first state
            if (start_cmd) begin
                // generate START (or repeated START)
                if (sr.busy) begin
                    cmd_state_next = REPEAT_START;
                end else begin
                    cmd_state_next = GEN_START;
                end
            end else if (wr_cmd) begin
                cmd_state_next = WRITE_BIT;
            end else if (rd_cmd) begin
                cmd_state_next = READ_BIT;
            end else if (stop_cmd) begin
                cmd_state_next = GEN_STOP;
            end
        end

        // -------------------------------------------------------------
        //  State machine transitions (only when a command is active)
        // -------------------------------------------------------------
        if (sr.tip) begin
            case (cmd_state)
                IDLE: begin
                    // should not stay here when TIP=1 – move to appropriate state
                    // (handled above)
                end
                // ---------- START ----------
                GEN_START: begin
                    // Ensure bus idle before pulling SDA low while SCL high
                    if (scl_i && sda_i) begin
                        sda_o = 1'b0;                  // pull SDA low -> START
                        start_condition_seen = 1'b1;
                        sr_next.busy = 1'b1;            // BUSY set on START
                        // after one low phase move to next step
                        if (clk_state == CLK_HIGH) begin
                            // after high phase, release SDA
                            sda_o = 1'b1;
                            // decide next operation
                            if (wr_cmd)   cmd_state_next = WRITE_BIT;
                            else if (rd_cmd) cmd_state_next = READ_BIT;
                            else if (stop_cmd) cmd_state_next = GEN_STOP;
                            else cmd_state_next = IDLE;
                        end
                    end
                end
                // ---------- REPEATED START ----------
                REPEAT_START: begin
                    // Release SDA then SCL, then generate a normal START
                    if (clk_state == CLK_HIGH && sda_i) begin
                        // release both lines (already released)
                        sda_o = 1'b0;                // pull SDA low -> repeated START
                        start_condition_seen = 1'b1;
                        sr_next.busy = 1'b1;
                        if (clk_state == CLK_HIGH) begin
                            sda_o = 1'b1;
                            if (wr_cmd)   cmd_state_next = WRITE_BIT;
                            else if (rd_cmd) cmd_state_next = READ_BIT;
                            else if (stop_cmd) cmd_state_next = GEN_STOP;
                            else cmd_state_next = IDLE;
                        end
                    end
                end
                // ---------- WRITE BYTE ----------
                WRITE_BIT: begin
                    // Drive data during low phase
                    if (clk_state == CLK_LOW) begin
                        tx_bit = txr[7-bit_cnt];
                        sda_o = tx_bit;
                    end else begin // high phase – sample ack later
                        sda_o = 1'b1; // release line after bit transferred
                        if (clk_state == CLK_HIGH && clk_cnt == p_val-1) begin
                            // advance bit counter
                            if (bit_cnt == 3'd7) begin
                                // all data bits done, move to ACK
                                bit_cnt_next = 3'd0;
                                cmd_state_next = WRITE_ACK;
                            end else begin
                                bit_cnt_next = bit_cnt + 1;
                            end
                        end
                    end
                end
                WRITE_ACK: begin
                    // Ninth clock pulse – release SDA and sample the line
                    if (clk_state == CLK_LOW) begin
                        sda_o = 1'b1; // release for ACK
                    end else begin // high phase – sample ack
                        if (clk_state == CLK_HIGH && scl_i) begin
                            rx_ack = sda_i; // 0 = ACK, 1 = NACK
                            sr_next.rx_ack = rx_ack;
                            // write complete
                            sr_next.iflag = 1'b1;
                            // stop condition if requested
                            if (stop_cmd) cmd_state_next = GEN_STOP;
                            else begin
                                sr_next.tip = 1'b0;
                                cmd_state_next = IDLE;
                            end
                        end
                    end
                end
                // ---------- READ BYTE ----------
                READ_BIT: begin
                    // Release SDA, sample data during high phase
                    if (clk_state == CLK_LOW) begin
                        sda_o = 1'b1; // release line for slave to drive
                    end else begin // high phase
                        if (clk_state == CLK_HIGH && scl_i) begin
                            // sample data bit
                            rx_bit = sda_i;
                            // shift into receive register
                            rxr = {rxr[6:0], rx_bit};
                            // after 8 bits, go to ACK phase
                            if (bit_cnt == 3'd7) begin
                                bit_cnt_next = 3'd0;
                                cmd_state_next = READ_ACK;
                            end else begin
                                bit_cnt_next = bit_cnt + 1;
                            end
                        end
                    end
                end
                READ_ACK: begin
                    // Ninth clock pulse – drive ACK/NACK according to ACK bit
                    if (clk_state == CLK_LOW) begin
                        if (ack_bit) sda_o = 1'b1; // NACK -> release
                        else        sda_o = 1'b0; // ACK  -> pull low
                    end else begin // high phase – complete
                        if (clk_state == CLK_HIGH && scl_i) begin
                            // command finished
                            sr_next.iflag = 1'b1;
                            if (stop_cmd) cmd_state_next = GEN_STOP;
                            else begin
                                sr_next.tip = 1'b0;
                                cmd_state_next = IDLE;
                            end
                        end
                    end
                end
                // ---------- STOP ----------
                GEN_STOP: begin
                    // Generate STOP: SDA rises while SCL high
                    if (scl_i && sda_i) begin
                        // ensure SDA low before rising SCL (already ensured by previous state)
                        // release SCL first then SDA
                        scl_o = 1'b1; // release clock (already high)
                        // wait for SCL high
                        if (scl_i) begin
                            sda_o = 1'b1; // release data -> STOP
                            stop_condition_seen = 1'b1;
                            sr_next.busy = 1'b0;
                            sr_next.tip  = 1'b0;
                            cmd_state_next = IDLE;
                        end
                    end else begin
                        // ensure both lines low before generating STOP
                        scl_o = 1'b0;
                        sda_o = 1'b0;
                    end
                end
                DONE: begin
                    // terminal state – return to IDLE
                    cmd_state_next = IDLE;
                end
                default: cmd_state_next = IDLE;
            endcase
        end else begin
            // No command active – ensure lines released
            sda_o = 1'b1;
            scl_o = 1'b1;
        end
    end

    // -------------------------------------------------------------
    //  Status bits update (TIP, BUSY, IF, AL)
    // -------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sr <= '{default:0};
        end else begin
            sr <= sr_next;
        end
    end

    // -------------------------------------------------------------
    //  Interrupt output
    // -------------------------------------------------------------
    assign inta_o = sr.iflag && ctr[6]; // IF && IEN

endmodule
