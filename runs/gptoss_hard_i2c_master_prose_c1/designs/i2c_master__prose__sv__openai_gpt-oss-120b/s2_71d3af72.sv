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
    logic [7:0] prer_l;    // prescale low byte
    logic [7:0] prer_h;    // prescale high byte
    logic [7:0] ctr;       // control register
    logic [7:0] txr;       // transmit register
    logic [7:0] rxr;       // receive register
    logic [7:0] cr;        // command register (write only)
    // ------------------------------------------------------------
    // Status bits (SR)
    // ------------------------------------------------------------
    logic       rxack;     // bit 7
    logic       busy;      // bit 6
    logic       al;        // bit 5
    logic       tip;       // bit 1
    logic       iflag;     // bit 0
    // ------------------------------------------------------------
    // Combined prescale value (P = prescale+1)
    // ------------------------------------------------------------
    logic [15:0] prescale;
    assign prescale = {prer_h,prer_l};

    // ------------------------------------------------------------
    // Simple bus interface (single cycle ack)
    // ------------------------------------------------------------
    logic        access_pending;
    logic [2:0] lat_adr;
    logic        lat_we;
    logic [7:0] lat_dat_i;
    logic [7:0] read_data;

    // capture request
    always_ff @(posedge clk) begin
        if (rst) begin
            access_pending <= 1'b0;
            lat_adr        <= 3'd0;
            lat_we         <= 1'b0;
            lat_dat_i      <= 8'd0;
        end else if (cyc_i && stb_i && !access_pending) begin
            access_pending <= 1'b1;
            lat_adr        <= adr_i;
            lat_we         <= we_i;
            lat_dat_i      <= dat_i;
        end
    end

    // generate ack and perform the access
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o      <= 1'b0;
            // reset registers
            prer_l     <= 8'hFF;
            prer_h     <= 8'hFF;
            ctr        <= 8'h00;
            txr        <= 8'h00;
            rxr        <= 8'h00;
            cr         <= 8'h00;
            // status bits
            rxack      <= 1'b0;
            busy       <= 1'b0;
            al         <= 1'b0;
            tip        <= 1'b0;
            iflag      <= 1'b0;
        end else begin
            // default ack low
            ack_o <= 1'b0;

            if (access_pending) begin
                ack_o <= 1'b1;                 // single‑cycle ACK
                // write side
                if (lat_we) begin
                    unique case (lat_adr)
                        3'd0: prer_l <= lat_dat_i;
                        3'd1: prer_h <= lat_dat_i;
                        3'd2: ctr    <= lat_dat_i;
                        3'd3: txr    <= lat_dat_i;
                        3'd4: begin
                                 cr <= lat_dat_i;
                                 // IACK handling
                                 if (lat_dat_i[0]) begin
                                     iflag <= 1'b0;       // clear interrupt flag
                                 end
                                 // start a new command if any command bits are set and EN=1
                                 if ((|lat_dat_i[7:4]) && ctr[7]) begin
                                     // command bits captured for state machine
                                 end
                              end
                        default: ; // no write side for read‑only registers
                    endcase
                end
                // read side – capture data to present while ack_o = 1
                if (!lat_we) begin
                    unique case (lat_adr)
                        3'd0: read_data <= prer_l;
                        3'd1: read_data <= prer_h;
                        3'd2: read_data <= ctr;
                        3'd3: read_data <= rxr;
                        3'd4: begin
                                  // status register composition
                                  read_data <= {rxack, busy, al, 3'd0, tip, 1'b0, iflag};
                              end
                        default: read_data <= 8'h00;
                    endcase
                end
                access_pending <= 1'b0;
            end
        end
    end

    assign dat_o = read_data;

    // ------------------------------------------------------------
    // Interrupt output
    // ------------------------------------------------------------
    assign inta_o = iflag && ctr[6];   // IF && IEN

    // ------------------------------------------------------------
    // Timer – counts prescale cycles (P = prescale+1)
    // ------------------------------------------------------------
    logic [15:0] timer_cnt;
    logic        timer_running;
    logic        timer_done;

    always_ff @(posedge clk) begin
        if (rst) begin
            timer_cnt     <= 16'd0;
            timer_running <= 1'b0;
        end else if (timer_running) begin
            if (timer_cnt == prescale) begin
                timer_running <= 1'b0;
            end else begin
                timer_cnt <= timer_cnt + 16'd1;
            end
        end
    end

    // start a new count
    task automatic start_timer;
        begin
            timer_cnt     <= 16'd0;
            timer_running <= 1'b1;
        end
    endtask

    assign timer_done = (timer_running && (timer_cnt == prescale));

    // ------------------------------------------------------------
    // I2C state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_START_SETUP,      // wait for bus idle, then start condition
        ST_START,            // generate START
        ST_TX_BIT_LOW,       // drive data bit while SCL low
        ST_TX_BIT_HIGH,      // SCL high – sample ACK after last bit
        ST_TX_ACK,           // ninth clock – sample slave ACK
        ST_RX_BIT_LOW,       // release SDA, SCL low
        ST_RX_BIT_HIGH,      // SCL high – sample data bit
        ST_RX_ACK_LOW,       // drive ACK after read
        ST_RX_ACK_HIGH,      // release ACK clock
        ST_STOP_SETUP,       // wait for conditions before STOP
        ST_STOP,             // generate STOP
        ST_CMD_DONE,         // command finished
        ST_ARB_LOST          // arbitration lost handling
    } state_t;

    state_t state, nxt_state;

    // capture command fields when CR is written
    logic cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack, cmd_iack;
    always_comb begin
        cmd_sta   = cr[7];
        cmd_sto   = cr[6];
        cmd_rd    = cr[5];
        cmd_wr    = cr[4];
        cmd_ack   = cr[3];
        cmd_iack  = cr[0];
    end

    // shift registers
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;
    logic [2:0] bit_cnt;   // counts 7..0

    // edge detection for arbitration / STOP detection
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

    // arbitration loss detection (released SDA while SCL high && line low)
    logic arb_lost;
    always_comb begin
        arb_lost = 1'b0;
        if (state != ST_IDLE && state != ST_ARB_LOST) begin
            // condition 1: we released SDA (sda_o==1) and line forced low while SCL high
            if (sda_o && !sda_i && scl_i) begin
                arb_lost = 1'b1;
            end
            // condition 2: unexpected STOP (rising SDA while SCL high) generated by another master
            if (!sda_o && !sda_i && sda_i && sda_i_d == 1'b0 && scl_i && !cmd_sto) begin
                // rising edge of SDA while SCL high and we are not generating a STOP
                arb_lost = 1'b1;
            end
        end
    end

    // next‑state combinational logic
    always_comb begin
        // defaults
        nxt_state = state;

        case (state)
            ST_IDLE: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (cr[7:4] != 4'b0 && ctr[7]) begin        // command bits present & EN
                    // start a new command
                    nxt_state = (cmd_sta) ? ST_START_SETUP : ST_CMD_DONE;
                end
            end
            // --------------------------------------------------------
            // START generation (requires bus idle)
            // --------------------------------------------------------
            ST_START_SETUP: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (scl_i && sda_i) begin
                    // both lines high – wait one period for proper timing
                    if (timer_done) begin
                        nxt_state = ST_START;
                    end
                end
            end
            ST_START: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else begin
                    // pull SDA low while SCL high – start condition
                    // after pulling low we drive SCL low to begin clocking
                    if (timer_done) begin
                        // decide next phase based on command
                        if (cmd_wr) begin
                            nxt_state = ST_TX_BIT_LOW;
                        end else if (cmd_rd) begin
                            nxt_state = ST_RX_BIT_LOW;
                        end else if (cmd_sto) begin
                            nxt_state = ST_STOP_SETUP;
                        end else begin
                            nxt_state = ST_CMD_DONE;
                        end
                    end
                end
            end
            // --------------------------------------------------------
            // Write byte (master transmitter)
            // --------------------------------------------------------
            ST_TX_BIT_LOW: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    nxt_state = ST_TX_BIT_HIGH;
                end
            end
            ST_TX_BIT_HIGH: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    if (bit_cnt == 0) begin
                        nxt_state = ST_TX_ACK;      // after last data bit, go to ACK phase
                    end else begin
                        nxt_state = ST_TX_BIT_LOW;   // next data bit
                    end
                end
            end
            ST_TX_ACK: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    nxt_state = ST_CMD_DONE;        // command finished, maybe generate STOP later
                end
            end
            // --------------------------------------------------------
            // Read byte (master receiver)
            // --------------------------------------------------------
            ST_RX_BIT_LOW: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    nxt_state = ST_RX_BIT_HIGH;
                end
            end
            ST_RX_BIT_HIGH: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    if (bit_cnt == 0) begin
                        nxt_state = ST_RX_ACK_LOW;    // after all bits received, ACK/NACK phase
                    end else begin
                        nxt_state = ST_RX_BIT_LOW;   // next data bit
                    end
                end
            end
            ST_RX_ACK_LOW: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    nxt_state = ST_RX_ACK_HIGH;
                end
            end
            ST_RX_ACK_HIGH: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    nxt_state = ST_CMD_DONE;
                end
            end
            // --------------------------------------------------------
            // STOP generation
            // --------------------------------------------------------
            ST_STOP_SETUP: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (scl_i && sda_i) begin
                    if (timer_done) begin
                        nxt_state = ST_STOP;
                    end
                end
            end
            ST_STOP: begin
                if (arb_lost) begin
                    nxt_state = ST_ARB_LOST;
                end else if (timer_done) begin
                    nxt_state = ST_CMD_DONE;
                end
            end
            // --------------------------------------------------------
            // Command done – update status bits
            // --------------------------------------------------------
            ST_CMD_DONE: begin
                // stay in DONE state one cycle then return to IDLE
                nxt_state = ST_IDLE;
            end
            // --------------------------------------------------------
            // Arbitration lost handling
            // --------------------------------------------------------
            ST_ARB_LOST: begin
                // release the bus and set status flags
                nxt_state = ST_IDLE;
            end
            default: nxt_state = ST_IDLE;
        endcase
    end

    // sequential state register and timer start control
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= ST_IDLE;
            bit_cnt      <= 3'd7;
            tx_shift     <= 8'd0;
            rx_shift     <= 8'd0;
            // status bits cleared
            rxack        <= 1'b0;
            busy         <= 1'b0;
            al           <= 1'b0;
            tip          <= 1'b0;
            iflag        <= 1'b0;
            // I2C line drivers default released
            scl_o        <= 1'b1;
            sda_o        <= 1'b1;
            // timer not running
            timer_running<= 1'b0;
        end else begin
            state <= nxt_state;

            // default line drivers – overridden per state below
            scl_o <= 1'b1;
            sda_o <= 1'b1;

            // timer start when entering a new state that requires a timing period
            case (nxt_state)
                ST_START_SETUP,
                ST_START,
                ST_TX_BIT_LOW,
                ST_TX_BIT_HIGH,
                ST_TX_ACK,
                ST_RX_BIT_LOW,
                ST_RX_BIT_HIGH,
                ST_RX_ACK_LOW,
                ST_RX_ACK_HIGH,
                ST_STOP_SETUP,
                ST_STOP: begin
                    if (!timer_running) start_timer();
                end
                default: begin
                    // no timer needed
                end
            endcase

            // ----------------------------------------------------------------
            // State‑specific actions (outputs, counters, status updates)
            // ----------------------------------------------------------------
            case (state)
                ST_IDLE: begin
                    // release bus lines
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    // clear command flags
                    tip    <= 1'b0;
                end
                ST_START_SETUP: begin
                    // bus idle – keep released, wait for timer
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
                ST_START: begin
                    // generate START: SDA low while SCL high, then pull SCL low
                    if (!timer_running) begin
                        // first half – pull SDA low while SCL high
                        sda_o <= 1'b0;
                        scl_o <= 1'b1;
                    end else if (timer_done) begin
                        // second half – drive SCL low to start clocking
                        sda_o <= 1'b0;
                        scl_o <= 1'b0;
                    end
                end
                // -------------------- WRITE BYTE --------------------
                ST_TX_BIT_LOW: begin
                    // drive current data bit (0 = pull low, 1 = release)
                    sda_o <= tx_shift[bit_cnt];
                    scl_o <= 1'b0;               // keep clock low
                end
                ST_TX_BIT_HIGH: begin
                    // release SCL – let it go high (may be stretched)
                    scl_o <= 1'b1;
                    // keep SDA unchanged during high
                end
                ST_TX_ACK: begin
                    // ninth clock – release SDA and sample slave ACK on high phase
                    sda_o <= 1'b1;               // release data line
                    scl_o <= 1'b0;               // start low phase of ACK bit
                end
                // -------------------- READ BYTE --------------------
                ST_RX_BIT_LOW: begin
                    // release SDA (master reads)
                    sda_o <= 1'b1;
                    scl_o <= 1'b0;
                end
                ST_RX_BIT_HIGH: begin
                    // let SCL go high, sample SDA
                    scl_o <= 1'b1;
                    if (timer_done) begin
                        // sample data bit on high phase
                        rx_shift[bit_cnt] <= sda_i;
                    end
                end
                ST_RX_ACK_LOW: begin
                    // drive ACK/NACK after receiving byte
                    sda_o <= ~cmd_ack;   // ACK=0 -> pull low, NACK=1 -> release
                    scl_o <= 1'b0;
                end
                ST_RX_ACK_HIGH: begin
                    // clock the ACK bit
                    scl_o <= 1'b1;
                end
                // -------------------- STOP --------------------
                ST_STOP_SETUP: begin
                    // bus idle before STOP – keep released
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
                ST_STOP: begin
                    // generate STOP: SDA rises while SCL high
                    if (!timer_running) begin
                        // ensure SDA low, SCL high before raising SDA
                        sda_o <= 1'b0;
                        scl_o <= 1'b1;
                    end else if (timer_done) begin
                        sda_o <= 1'b1;   // release SDA → rising edge -> STOP
                        scl_o <= 1'b1;
                    end
                end
                // -------------------- COMMAND DONE --------------------
                ST_CMD_DONE: begin
                    // update status flags
                    busy  <= 1'b0;
                    tip   <= 1'b0;
                    iflag <= 1'b1;         // command completed
                    // capture received byte if a read was performed
                    if (cmd_rd) begin
                        rxr   <= rx_shift;
                    end
                    // capture ACK result for write
                    if (cmd_wr) begin
                        // RxACK = sampled SDA during ACK clock (active low = slave ACK)
                        rxack <= sda_i;   // 0 means ACK received
                    end
                end
                // -------------------- ARBITRATION LOST --------------------
                ST_ARB_LOST: begin
                    // release both lines
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    // set status bits
                    al    <= 1'b1;
                    busy  <= 1'b0;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                end
                default: begin
                    // keep lines released
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
            endcase

            // ----------------------------------------------------------------
            // Bit counter handling
            // ----------------------------------------------------------------
            if (state == ST_TX_BIT_HIGH && timer_done) begin
                if (bit_cnt != 0) bit_cnt <= bit_cnt - 3'd1;
                else begin
                    // after last data bit, prepare ACK phase
                    bit_cnt <= 3'd0;
                end
            end
            if (state == ST_RX_BIT_HIGH && timer_done) begin
                if (bit_cnt != 0) bit_cnt <= bit_cnt - 3'd1;
                else begin
                    bit_cnt <= 3'd0;
                end
            end

            // ----------------------------------------------------------------
            // Load transmit shift register when a new write command appears
            // ----------------------------------------------------------------
            if (state == ST_IDLE && cr[7:4] != 4'b0 && ctr[7]) begin
                tx_shift <= txr;
                bit_cnt  <= 3'd7;
                // start BUSY when START is generated
                if (cmd_sta) busy <= 1'b1;
            end

            // ----------------------------------------------------------------
            // Clear AL on new START command
            // ----------------------------------------------------------------
            if (state == ST_START && timer_done) begin
                al <= 1'b0;   // clear arbitration lost flag on successful start
            end
        end
    end

endmodule
