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
    // ----------------------------------------------------------------
    // Register map
    // ----------------------------------------------------------------
    // PRER   : 16‑bit prescale (addresses 0,1)
    // CTR    : 8‑bit control   (address 2)
    // TXR    : transmit register (address 3 write)
    // RXR    : receive register  (address 3 read)
    // CR     : command register (address 4 write)
    // SR     : status register   (address 4 read)
    // ----------------------------------------------------------------

    // ----------------------------------------------------------------
    // Internal registers
    // ----------------------------------------------------------------
    logic [15:0] prer;          // prescale
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register
    logic [7:0]  cr;            // command register (write‑only)
    logic [7:0]  sr;            // status register (read‑only)

    // ----------------------------------------------------------------
    // Control bits (CTR)
    // ----------------------------------------------------------------
    // bit0 – EN   (enable core)
    // bit1 – IEN  (interrupt enable)
    // ----------------------------------------------------------------
    logic        en; assign en = ctr[0];
    logic        ien; assign ien = ctr[1];

    // ----------------------------------------------------------------
    // Command bits (CR)
    // ----------------------------------------------------------------
    // bit7 – IACK (clear IF)
    // bit4 – ACK  (when reading, value to send as ACK/NACK)
    // bit3 – WR   (write byte)
    // bit2 – RD   (read byte)
    // bit1 – STO  (generate STOP)
    // bit0 – STA  (generate START)
    // ----------------------------------------------------------------
    logic        cr_iack; assign cr_iack = cr[7];
    logic        cr_ack; assign cr_ack = cr[4];
    logic        cr_wr; assign cr_wr = cr[3];
    logic        cr_rd; assign cr_rd = cr[2];
    logic        cr_sto; assign cr_sto = cr[1];
    logic        cr_sta; assign cr_sta = cr[0];

    // ----------------------------------------------------------------
    // Status bits (SR)
    // ----------------------------------------------------------------
    // bit7 – IF     (interrupt flag)
    // bit6 – TIP    (transfer in progress)
    // bits5‑3 – 0 (reserved)
    // bit2 – AL     (arbitration lost)
    // bit1 – BUSY   (core busy)
    // bit0 – RxACK  (acknowledge from slave after write)
    // ----------------------------------------------------------------
    logic        sr_if;
    logic        sr_tip;
    logic        sr_al;
    logic        sr_busy;
    logic        sr_rxack;

    // ----------------------------------------------------------------
    // Bus interface – simple wishbone‑like hand‑shaking
    // ----------------------------------------------------------------
    // ack_o is asserted for one clock after a valid transaction.
    logic ack_q;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_q <= 1'b0;
        end else begin
            ack_q <= (cyc_i && stb_i) ? 1'b1 : 1'b0;
        end
    end
    assign ack_o = ack_q;

    // Register write side
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
            cr   <= 8'h00;
        end else if (cyc_i && stb_i && we_i) begin
            unique case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: ctr         <= {dat_i[0],dat_i[1],dat_i[2],dat_i[3],dat_i[4],dat_i[5],dat_i[6],dat_i[7]};
                3'd3: txr         <= dat_i;               // write TXR
                3'd4: begin
                    cr <= {dat_i[0],dat_i[1],dat_i[2],dat_i[3],dat_i[4],dat_i[5],dat_i[6],dat_i[7]};                       // latch command
                    if (dat_i[0]) sr_if <= 1'b0;        // IACK clears IF
                end
                default: ; // no other writable registers
            endcase
        end
    end

    // Register read side (combinatorial)
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = {ctr[0],ctr[1],ctr[2],ctr[3],ctr[4],ctr[5],ctr[6],ctr[7]};
            3'd3:   dat_o = rxr;            // read RXR
            3'd4:   dat_o = {sr_rxack, sr_busy, sr_al, 3'b0, sr_tip, sr_if};
            default: dat_o = 8'h00;
        endcase
    end

    // ----------------------------------------------------------------
    // Interrupt output
    // ----------------------------------------------------------------
    // inta_o = IF && IEN  (asynchronous with up to 2‑cycle latency – here 0‑latency)
    assign inta_o = sr_if && ien;

    // ----------------------------------------------------------------
    // I2C core – prescaler and clock generator
    // ----------------------------------------------------------------
    logic [15:0] clk_cnt;       // counts from 0 to prer
    logic        scl_int;       // internal clock phase (0 = low, 1 = high)

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt <= 16'd0;
            scl_int <= 1'b1;                // start in high phase (released)
        end else begin
            if (clk_cnt == prer) begin
                clk_cnt <= 16'd0;
                scl_int <= ~scl_int;
            end else begin
                clk_cnt <= clk_cnt + 1'b1;
            end
        end
    end

    // Open‑drain output driver: low = 0, released = 1
    assign scl_o = scl_int ? 1'b1 : 1'b0; // drive low during low phase

    // ----------------------------------------------------------------
    // Command processing state machine
    // ----------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE   = 4'd0,
        S_START  = 4'd1,
        S_WRBIT  = 4'd2,
        S_RDBIT  = 4'd3,
        S_ACKBIT = 4'd4,
        S_STOP   = 4'd5,
        S_WAIT   = 4'd6
    } state_t;

    state_t state, nxt_state;

    // shift registers for TX/RX
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;
    logic [3:0] bit_cnt;                 // counts 0‑8
    logic       ack_sampled;            // slave ACK after write
    logic       arbitration_lost;

    // ----------------------------------------------------------------
    // Next‑state combinatorial logic
    // ----------------------------------------------------------------
    always_comb begin
        nxt_state = state;
        case (state)
            S_IDLE: begin
                if (en && (cr_sta || cr_wr || cr_rd || cr_sto)) begin
                    if (cr_sta)               nxt_state = S_START;
                    else if (cr_wr)           nxt_state = S_WRBIT;
                    else if (cr_rd)           nxt_state = S_RDBIT;
                    else if (cr_sto)          nxt_state = S_STOP;
                end
            end
            S_START: begin
                // start condition generated in one low‑phase then move on
                if (scl_int)               nxt_state = (cr_wr) ? S_WRBIT :
                                                   (cr_rd) ? S_RDBIT :
                                                   (cr_sto) ? S_STOP : S_IDLE;
            end
            S_WRBIT: begin
                // each data bit occupies a full clock cycle (low+high)
                if (bit_cnt == 4'd0 && scl_int) begin // after 9th clock (ACK)
                    nxt_state = S_ACKBIT;
                end
            end
            S_RDBIT: begin
                if (bit_cnt == 4'd0 && scl_int) begin // after 8th data bit
                    nxt_state = S_ACKBIT;            // we generate ACK/NACK
                end
            end
            S_ACKBIT: begin
                // after ACK/NACK bit, possibly STOP or back to idle
                if (cr_sto)               nxt_state = S_STOP;
                else                      nxt_state = S_IDLE;
            end
            S_STOP: begin
                // stop generated in one low‑phase then return to idle
                if (scl_int)               nxt_state = S_IDLE;
            end
            default: nxt_state = S_IDLE;
        endcase
    end

    // ----------------------------------------------------------------
    // Sequential state update and output generation
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state            <= S_IDLE;
            bit_cnt          <= 4'd8;
            tx_shift         <= 8'd0;
            rx_shift         <= 8'd0;
            rxr              <= 8'd0;
            sr_if            <= 1'b0;
            sr_tip           <= 1'b0;
            sr_al            <= 1'b0;
            sr_busy          <= 1'b0;
            sr_rxack         <= 1'b0;
            sda_o            <= 1'b1;        // released
            arbitration_lost <= 1'b0;
        end else begin
            state <= nxt_state;

            // BUSY and TIP flags
            sr_busy <= (state != S_IDLE);
            sr_tip  <= (state != S_IDLE) && (state != S_WAIT);

            // Latch shift registers at command start
            if (state == S_IDLE) begin
                tx_shift <= txr;
                bit_cnt  <= 4'd8;
                arbitration_lost <= 1'b0;
                sda_o    <= 1'b1;            // release line before start
            end

            // ----------------------------------------------------------------
            // START condition generation
            // ----------------------------------------------------------------
            if (state == S_START) begin
                // START: while SCL is high, pull SDA low
                if (scl_int) begin
                    sda_o <= 1'b0;          // pull low
                end
            end

            // ----------------------------------------------------------------
            // WRITE byte handling (wr)
            // ----------------------------------------------------------------
            if (state == S_WRBIT) begin
                if (!scl_int) begin
                    // low phase – present next data bit
                    sda_o <= tx_shift[7];
                end else begin
                    // high phase – shift after the high edge
                    tx_shift <= {tx_shift[6:0], 1'b0};
                    if (bit_cnt != 0) bit_cnt <= bit_cnt - 1'b1;

                    // Arbitration detection (if we released the line but see low)
                    if (sda_o && !sda_i) begin
                        arbitration_lost <= 1'b1;
                    end
                end
            end

            // ----------------------------------------------------------------
            // READ byte handling (rd)
            // ----------------------------------------------------------------
            if (state == S_RDBIT) begin
                if (scl_int) begin
                    // sample data on high phase
                    rx_shift <= {rx_shift[6:0], sda_i};
                    if (bit_cnt != 0) bit_cnt <= bit_cnt - 1'b1;
                end else begin
                    // drive SDA low during ACK/NACK phase later
                    sda_o <= 1'b1;          // release during data bits
                end
            end

            // ----------------------------------------------------------------
            // ACK/NACK handling (both read and write)
            // ----------------------------------------------------------------
            if (state == S_ACKBIT) begin
                // Ninth clock pulse – drive ACK if we are a reader, otherwise sample ACK
                if (cr_rd) begin
                    // master is receiver – drive ACK/NACK according to cr_ack
                    sda_o <= cr_ack ? 1'b1 : 1'b0;   // 1 = release (NACK), 0 = pull low (ACK)
                end else begin
                    // master is transmitter – sample slave ACK
                    sr_rxack <= ~sda_i;            // slave pulls low for ACK
                end
            end

            // ----------------------------------------------------------------
            // STOP condition generation
            // ----------------------------------------------------------------
            if (state == S_STOP) begin
                // STOP: while SCL high, release SDA (it was low)
                if (scl_int) begin
                    sda_o <= 1'b1;          // release line -> STOP
                end else begin
                    // ensure SDA low during low phase of STOP
                    sda_o <= 1'b0;
                end
            end

            // ----------------------------------------------------------------
            // Completion handling
            // ----------------------------------------------------------------
            // On transition to IDLE, commit results and flags
            if (state != S_IDLE && nxt_state == S_IDLE) begin
                // command finished
                sr_if   <= 1'b1;               // set interrupt flag
                // capture received byte if it was a read
                if (cr_rd) rxr <= rx_shift;
                // arbitration loss handling
                if (arbitration_lost) begin
                    sr_al   <= 1'b1;
                    sr_if   <= 1'b1;           // IF also set on arbitration loss
                    // release bus lines immediately (within 4 cycles – modelled as now)
                    sda_o   <= 1'b1;
                end else begin
                    sr_al   <= 1'b0;
                end
                // clear command register after execution
                cr <= 8'h00;
            end
        end
    end

endmodule
