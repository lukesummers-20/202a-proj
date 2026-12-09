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
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register (write only)
    logic [7:0]  rxr;           // receive register (read only)
    // command register is write‑only, but we need to latch it
    logic [7:0]  cr_latched;

    // Status bits (internal)
    logic        rx_ack;        // SR[7]
    logic        busy;          // SR[6]
    logic        arblost;       // SR[5] (AL)
    logic        tip;           // SR[1]
    logic        iflag;         // SR[0]

    // ------------------------------------------------------------
    // Bus interface – register read/write and acknowledge generation
    // ------------------------------------------------------------
    // one‑cycle acknowledge hand‑shake
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                if (we_i) begin
                    // write access
                    unique case (adr_i)
                        3'd0:    prer[7:0]   <= dat_i;
                        3'd1:    prer[15:8]  <= dat_i;
                        3'd2:    ctr         <= dat_i;
                        3'd3:    txr         <= dat_i;
                        3'd4:    cr_latched  <= dat_i; // command register
                        default: ; // ignore
                    endcase
                end else begin
                    // read access
                    unique case (adr_i)
                        3'd0:    dat_o <= prer[7:0];
                        3'd1:    dat_o <= prer[15:8];
                        3'd2:    dat_o <= ctr;
                        3'd3:    dat_o <= rxr;
                        3'd4:    dat_o <= {rx_ack, busy, arblost, 3'b0, tip, iflag};
                        default: dat_o <= 8'h00;
                    endcase
                end
            end else begin
                ack_o <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Interrupt request
    // ------------------------------------------------------------
    assign inta_o = iflag && ctr[6]; // IF && IEN

    // ------------------------------------------------------------
    // Edge detection for the external I2C bus
    // ------------------------------------------------------------
    logic prev_scl_i, prev_sda_i;
    logic scl_rising, scl_falling;
    logic sda_rising, sda_falling;

    always_ff @(posedge clk) begin
        if (rst) begin
            prev_scl_i <= 1'b1;
            prev_sda_i <= 1'b1;
        end else begin
            prev_scl_i <= scl_i;
            prev_sda_i <= sda_i;
        end
    end

    assign scl_rising  = (prev_scl_i == 1'b0) && (scl_i == 1'b1);
    assign scl_falling = (prev_scl_i == 1'b1) && (scl_i == 1'b0);
    assign sda_rising  = (prev_sda_i == 1'b0) && (sda_i == 1'b1) && (scl_i == 1'b1);
    assign sda_falling = (prev_sda_i == 1'b1) && (sda_i == 1'b0) && (scl_i == 1'b1);

    // ------------------------------------------------------------
    // Clock generator (prescaler based) – active only during a command
    // ------------------------------------------------------------
    logic [15:0] clk_div_cnt;
    logic        scl_int;          // internal SCL level (0 = low, 1 = high)
    logic        clk_en;           // enable prescaler when a command is running

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_div_cnt <= 16'd0;
            scl_int     <= 1'b1;   // bus idle high
        end else if (clk_en) begin
            if (clk_div_cnt == 16'd0) begin
                scl_int     <= ~scl_int;
                clk_div_cnt <= prer;
            end else begin
                clk_div_cnt <= clk_div_cnt - 16'd1;
            end
        end else begin
            scl_int <= 1'b1;        // release high when not generating a clock
        end
    end

    // ------------------------------------------------------------
    // State machine for I2C command processing
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START_1,      // pull SDA low while SCL high
        S_START_2,      // pull SCL low
        S_WR_BIT,       // transmit data bits
        S_WR_ACK,       // receive ACK after write
        S_RD_BIT,       // receive data bits
        S_RD_ACK,       // send ACK/NACK after read
        S_STOP_1,       // release SDA low (if not already)
        S_STOP_2,       // release SCL high
        S_STOP_3,       // release SDA high (STOP)
        S_CMD_DONE,
        S_ARB_LOST
    } state_t;

    state_t state, nxt_state;

    // command latched fields
    logic cr_sta, cr_sto, cr_rd, cr_wr, cr_ack, cr_iack;
    logic [7:0] cr_bits;

    // shift registers and counters
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;
    logic [3:0] bit_cnt;                 // counts 0..8

    // Arbitration lost detection
    logic arb_lost_now;

    // ------------------------------------------------------------
    // Latch command bits when CR is written
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cr_bits <= 8'h00;
        end else if (cyc_i && stb_i && we_i && (adr_i == 3'd4) && ack_o) begin
            cr_bits <= dat_i;
        end
    end

    // Decode command fields
    assign cr_sta   = cr_bits[7];
    assign cr_sto   = cr_bits[6];
    assign cr_rd    = cr_bits[5];
    assign cr_wr    = cr_bits[4];
    assign cr_ack   = cr_bits[3];
    assign cr_iack  = cr_bits[0];

    // ------------------------------------------------------------
    // Main sequential state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            clk_en      <= 1'b0;
            tx_shift    <= 8'h00;
            rx_shift    <= 8'h00;
            bit_cnt     <= 4'd0;
            rx_ack      <= 1'b0;
            busy        <= 1'b0;
            arblost     <= 1'b0;
            tip         <= 1'b0;
            iflag       <= 1'b0;
            // ensure open‑drain lines released
            scl_o       <= 1'b1;
            sda_o       <= 1'b1;
        end else begin
            // default line drivers (may be overridden below)
            scl_o <= (clk_en) ? (scl_int ? 1'b1 : 1'b0) : 1'b1;
            sda_o <= 1'b1; // released unless state forces low

            // arbitration lost detection (only while we try to send a high)
            arb_lost_now <= (sda_o == 1'b1) && (sda_i == 1'b0) && (scl_i == 1'b1);

            // update status bits for bus activity
            if (sda_falling) busy <= 1'b1;        // START seen
            if (sda_rising)  busy <= 1'b0;        // STOP seen

            // command processing FSM
            case (state)
                S_IDLE: begin
                    clk_en <= 1'b0;
                    tip    <= 1'b0;
                    // clear IF on IACK
                    if (cr_iack) iflag <= 1'b0;
                    // clear arbitration flag on a new STA command
                    if (cr_sta) arblost <= 1'b0;
                    // start a command when EN=1 and a valid command is present
                    if (ctr[7] && (cr_wr || cr_rd || cr_sto) && !cr_iack) begin
                        // latch data for write command
                        if (cr_wr) tx_shift <= txr;
                        // load counters for byte transfers
                        bit_cnt <= 4'd8;
                        // command causes bus activity
                        tip   <= 1'b1;
                        busy  <= (cr_sto) ? 1'b0 : 1'b1; // BUSY cleared only after STOP
                        clk_en <= 1'b1;
                        // start sequence
                        if (cr_sta) state <= S_START_1;
                        else if (cr_wr) state <= S_WR_BIT;
                        else if (cr_rd) state <= S_RD_BIT;
                        else if (cr_sto) state <= S_STOP_1;
                        else state <= S_CMD_DONE;
                    end
                end
                // ----------------------------------------------------
                // START condition (two sub‑states)
                // ----------------------------------------------------
                S_START_1: begin
                    // both lines high before we pull SDA low – ensure released
                    sda_o <= 1'b1;
                    scl_o <= 1'b1;
                    if (scl_int) begin // SCL is high
                        sda_o <= 1'b0; // pull SDA low -> START
                        state <= S_START_2;
                    end
                end
                S_START_2: begin
                    // after START, pull SCL low
                    if (scl_falling) begin
                        scl_o <= 1'b0; // pull clock low
                        // decide next step
                        if (cr_wr) state <= S_WR_BIT;
                        else if (cr_rd) state <= S_RD_BIT;
                        else if (cr_sto) state <= S_STOP_1;
                        else state <= S_CMD_DONE;
                    end
                end
                // ----------------------------------------------------
                // Write byte transfer
                // ----------------------------------------------------
                S_WR_BIT: begin
                    // drive data bit while SCL low
                    if (!scl_int) begin
                        sda_o <= tx_shift[7];
                    end
                    // on rising edge, shift
                    if (scl_rising) begin
                        tx_shift <= {tx_shift[6:0], 1'b0};
                        bit_cnt  <= bit_cnt - 4'd1;
                        if (bit_cnt == 4'd1) begin
                            // last data bit just transmitted, move to ACK phase
                            state <= S_WR_ACK;
                        end
                    end
                end
                S_WR_ACK: begin
                    // release SDA for ACK bit
                    sda_o <= 1'b1;
                    // sample ACK on SCL high
                    if (scl_rising) begin
                        rx_ack <= ~sda_i; // ACK low = slave acknowledged (RxACK=0)
                        state  <= S_CMD_DONE;
                    end
                end
                // ----------------------------------------------------
                // Read byte transfer
                // ----------------------------------------------------
                S_RD_BIT: begin
                    // release SDA to let slave drive
                    sda_o <= 1'b1;
                    // sample incoming bit on SCL high
                    if (scl_rising) begin
                        rx_shift <= {rx_shift[6:0], sda_i};
                        bit_cnt  <= bit_cnt - 4'd1;
                        if (bit_cnt == 4'd1) begin
                            // all 8 bits received
                            state <= S_RD_ACK;
                        end
                    end
                end
                S_RD_ACK: begin
                    // drive ACK/NACK bit during ninth clock
                    if (!scl_int) begin
                        sda_o <= cr_ack ? 1'b1 : 1'b0; // 0 = ACK (pull low), 1 = NACK (release)
                    end
                    if (scl_rising) begin
                        // ACK/NACK bit has been sent
                        rxr    <= rx_shift;
                        state  <= S_CMD_DONE;
                    end
                end
                // ----------------------------------------------------
                // STOP condition (three sub‑states)
                // ----------------------------------------------------
                S_STOP_1: begin
                    // ensure SDA low while SCL low
                    if (!scl_int) sda_o <= 1'b0;
                    // release SCL to high
                    if (scl_falling) begin
                        scl_o <= 1'b1; // release clock
                        state <= S_STOP_2;
                    end
                end
                S_STOP_2: begin
                    // wait until SCL is high
                    if (scl_int) begin
                        // now release SDA to generate STOP
                        sda_o <= 1'b1;
                        state <= S_STOP_3;
                    end
                end
                S_STOP_3: begin
                    // STOP condition complete
                    busy  <= 1'b0;
                    state <= S_CMD_DONE;
                end
                // ----------------------------------------------------
                // Command finished
                // ----------------------------------------------------
                S_CMD_DONE: begin
                    clk_en <= 1'b0;
                    tip    <= 1'b0;
                    iflag  <= 1'b1; // set IF
                    // handle arbitration loss detection
                    if (arb_lost_now) begin
                        arblost <= 1'b1;
                        state   <= S_ARB_LOST;
                        iflag   <= 1'b1;
                    end else begin
                        state <= S_IDLE;
                    end
                end
                // ----------------------------------------------------
                // Arbitration lost – release lines quickly
                // ----------------------------------------------------
                S_ARB_LOST: begin
                    // release both lines
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    // stay in this state for a few cycles (max 4) then go idle
                    if (scl_rising) begin
                        // after a short release go back to idle
                        state <= S_IDLE;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Update status register bits (SR) continuously
    // ------------------------------------------------------------
    // (already maintained as individual signals; they are read directly)

endmodule
