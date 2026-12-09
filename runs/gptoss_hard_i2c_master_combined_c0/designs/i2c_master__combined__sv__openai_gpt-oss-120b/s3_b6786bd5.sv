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
    // Register file
    // --------------------------------------------------------------------
    typedef enum logic [2:0] {
        ADR_PRER_LO = 3'd0,
        ADR_PRER_HI = 3'd1,
        ADR_CTR     = 3'd2,
        ADR_TXR_RXR = 3'd3,
        ADR_CR_SR   = 3'd4,
        ADR_UNUSED5 = 3'd5,
        ADR_UNUSED6 = 3'd6,
        ADR_UNUSED7 = 3'd7
    } adr_t;

    // registers
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register
    logic [7:0]  cr;            // command register (latched)
    // status bits (SR)
    logic        rxack;         // bit 7
    logic        busy;          // bit 6
    logic        al;            // bit 5 arbitration lost
    logic        tip;           // bit 1
    logic        iflag;         // bit 0

    // --------------------------------------------------------------------
    // Bus interface (ack, dat_o)
    // --------------------------------------------------------------------
    logic ack_next;
    logic ack_r;                 // registered ack (one‑cycle pulse)
    logic [7:0] read_mux;

    // generate ack pulse on first cycle the access is seen
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_r <= 1'b0;
        end else begin
            ack_r <= (cyc_i && stb_i && !ack_r) ? 1'b1 : 1'b0;
        end
    end
    assign ack_o = ack_r;

    // read data mux
    always_comb begin
        case (adr_i)
            ADR_PRER_LO:   read_mux = prer[7:0];
            ADR_PRER_HI:   read_mux = prer[15:8];
            ADR_CTR:       read_mux = ctr;
            ADR_TXR_RXR:   read_mux = rxr;
            ADR_CR_SR:     read_mux = {rxack, busy, al, 3'b0, tip, iflag};
            default:       read_mux = 8'h00;
        endcase
    end
    // drive read data only during ack cycle
    always_ff @(posedge clk) begin
        if (rst) begin
            dat_o <= 8'h00;
        end else if (cyc_i && stb_i && !we_i && ack_r) begin
            dat_o <= read_mux;
        end
    end

    // --------------------------------------------------------------------
    // Register write handling
    // --------------------------------------------------------------------
    // write address decode
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
            cr   <= 8'h00;
        end else if (cyc_i && stb_i && we_i && ack_r) begin
            case (adr_i)
                ADR_PRER_LO:   prer[7:0]   <= dat_i;
                ADR_PRER_HI:   prer[15:8]  <= dat_i;
                ADR_CTR:       ctr        <= dat_i & 8'hC0; // only EN and IEN are writable
                ADR_TXR_RXR:   txr        <= dat_i;
                ADR_CR_SR:     cr         <= dat_i;      // command register (write‑only)
                default: ; // no action
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Command handling
    // --------------------------------------------------------------------
    // command latch (valid when a write to CR happens)
    logic cr_new;
    assign cr_new = (cyc_i && stb_i && we_i && ack_r && (adr_i == ADR_CR_SR));

    // tip flag (command in progress)
    always_ff @(posedge clk) begin
        if (rst) begin
            tip <= 1'b0;
        end else if (cr_new && ctr[7] && (cr[4] | cr[5] | cr[6])) begin
            // start a new command (RD, WR or STO) when EN=1
            tip <= 1'b1;
        end else if (tip && (state == ST_DONE)) begin
            tip <= 1'b0;
        end
    end

    // IF flag
    always_ff @(posedge clk) begin
        if (rst) begin
            iflag <= 1'b0;
        end else if (cr_new && cr[0]) begin
            // IACK clears IF
            iflag <= 1'b0;
        end else if (state == ST_DONE) begin
            iflag <= 1'b1;
        end else if (arb_lost) begin
            iflag <= 1'b1;
        end
    end

    // AL flag
    always_ff @(posedge clk) begin
        if (rst) begin
            al <= 1'b0;
        end else if (arb_lost) begin
            al <= 1'b1;
        end else if (cr_new && cr[7]) begin // STA clears AL
            al <= 1'b0;
        end
    end

    // RxACK capture (9th clock pulse after a WR)
    always_ff @(posedge clk) begin
        if (rst) begin
            rxack <= 1'b0;
        end else if (state == ST_ACK_BIT && cr[4]) begin // WR command
            // During the 9th clock we release SDA and sample sda_i
            rxack <= ~sda_i; // 0 = ack from slave
        end
    end

    // BUSY flag (observed on the bus)
    always_ff @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0;
        end else if (start_cond_seen) begin
            busy <= 1'b1;
        end else if (stop_cond_seen) begin
            busy <= 1'b0;
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_o <= 1'b0;
        end else begin
            // inta_o may be delayed up to two cycles – simple 2‑cycle pipeline
            logic inta_next;
            inta_next = iflag && ctr[6];
            inta_o <= inta_next;
        end
    end

    // --------------------------------------------------------------------
    // Simple I2C bit‑banging state machine
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE      = 4'd0,
        ST_START    = 4'd1,
        ST_SEND_BIT = 4'd2,
        ST_ACK_BIT  = 4'd3,
        ST_READ_BIT = 4'd4,
        ST_SEND_ACK = 4'd5,
        ST_STOP     = 4'd6,
        ST_DONE     = 4'd7,
        ST_ARB_LOST = 4'd8
    } fsm_state_t;

    fsm_state_t state, state_next;
    logic [3:0] bit_cnt; // 0..7

    // prescale counter – generates internal tick for half SCL period
    logic [15:0] tick_cnt;
    logic tick;          // asserted when counter wraps
    always_ff @(posedge clk) begin
        if (rst) begin
            tick_cnt <= 16'd0;
            tick     <= 1'b0;
        end else begin
            if (tick_cnt == 16'd0) begin
                tick_cnt <= prer;
                tick     <= 1'b1;
            end else begin
                tick_cnt <= tick_cnt - 16'd1;
                tick     <= 1'b0;
            end
        end
    end

    // SCL generation (open‑drain)
    // we drive low during the low phase of the internal clock, release otherwise
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_o <= 1'b1; // released
        end else if (tick) begin
            // toggle phase
            scl_o <= ~scl_o; // 0 = low phase, 1 = released (high)
        end
    end

    // Simple arbitration detection
    logic arb_lost;
    always_ff @(posedge clk) begin
        if (rst) begin
            arb_lost <= 1'b0;
        end else if (state == ST_SEND_BIT && cr[4] && sda_o && scl_i && !sda_i) begin
            // we tried to send a '1' (sda_o high) but line is low while clock high
            arb_lost <= 1'b1;
        end else if (state == ST_IDLE && stop_cond_seen && !cr[6]) begin
            // STOP observed while we are not generating it
            arb_lost <= 1'b1;
        end else begin
            arb_lost <= 1'b0;
        end
    end

    // State transition
    always_comb begin
        state_next = state;
        case (state)
            ST_IDLE: begin
                if (cr_new && ctr[7] && (cr[4] | cr[5] | cr[6])) begin
                    if (cr[7])        state_next = ST_START; // STA
                    else if (cr[4])  state_next = ST_SEND_BIT; // WR
                    else if (cr[5])  state_next = ST_READ_BIT; // RD
                    else if (cr[6])  state_next = ST_STOP;    // STO only
                end
            end
            ST_START: begin
                if (tick) state_next = ST_SEND_BIT; // after start go to first data phase
            end
            ST_SEND_BIT: begin
                if (tick) begin
                    if (bit_cnt == 4'd7) begin
                        state_next = ST_ACK_BIT; // after 8 bits
                    end else begin
                        state_next = ST_SEND_BIT; // stay sending
                    end
                end
            end
            ST_ACK_BIT: begin
                if (tick) begin
                    if (cr[6])   state_next = ST_STOP; // STO after write
                    else        state_next = ST_DONE;
                end
            end
            ST_READ_BIT: begin
                if (tick) begin
                    if (bit_cnt == 4'd7) begin
                        state_next = ST_SEND_ACK; // after 8 bits
                    end else begin
                        state_next = ST_READ_BIT;
                    end
                end
            end
            ST_SEND_ACK: begin
                if (tick) begin
                    if (cr[6]) state_next = ST_STOP;
                    else      state_next = ST_DONE;
                end
            end
            ST_STOP: begin
                if (tick) state_next = ST_DONE;
            end
            ST_DONE: begin
                state_next = ST_IDLE;
            end
            ST_ARB_LOST: begin
                // stay here until a new command is written
                if (cr_new) state_next = ST_IDLE;
            end
            default: state_next = ST_IDLE;
        endcase

        // arbitration loss forces state machine to ALARM state
        if (arb_lost) state_next = ST_ARB_LOST;
    end

    // State register
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= ST_IDLE;
            bit_cnt <= 4'd0;
        end else begin
            state   <= state_next;
            // bit counter handling
            if (state == ST_SEND_BIT || state == ST_READ_BIT) begin
                if (tick) bit_cnt <= bit_cnt + 4'd1;
            end else begin
                bit_cnt <= 4'd0;
            end
        end
    end

    // SDA output control
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_o <= 1'b1; // released
        end else begin
            case (state)
                ST_START: begin
                    // generate start: SDA low while SCL high
                    if (scl_i) sda_o <= 1'b0;
                    else      sda_o <= 1'b1; // wait for high phase
                end
                ST_SEND_BIT: begin
                    // output data bits, MSB first
                    if (scl_i) begin
                        // drive during low phase of SCL
                        sda_o <= txr[7 - bit_cnt];
                    end else begin
                        // release during high phase
                        sda_o <= 1'b1;
                    end
                end
                ST_ACK_BIT: begin
                    // release SDA for 9th clock, capture ack via rxack
                    sda_o <= 1'b1;
                end
                ST_READ_BIT: begin
                    // release SDA to sample slave
                    sda_o <= 1'b1;
                end
                ST_SEND_ACK: begin
                    // send ACK/NACK after a read
                    if (scl_i) begin
                        sda_o <= cr[3] ? 1'b1 : 1'b0; // ACK bit: 0 = ack (pull low), 1 = NACK (release)
                    end else begin
                        sda_o <= 1'b1;
                    end
                end
                ST_STOP: begin
                    // generate stop: SDA rises while SCL high
                    if (scl_i) sda_o <= 1'b1; // raise SDA
                    else      sda_o <= 1'b0; // keep low until clock goes high
                end
                ST_ARB_LOST: begin
                    // release both lines quickly (within 4 cycles – we just release)
                    sda_o <= 1'b1;
                end
                default: sda_o <= 1'b1;
            endcase
        end
    end

    // Capture received byte (RD command)
    always_ff @(posedge clk) begin
        if (rst) begin
            rxr <= 8'h00;
        end else if (state == ST_READ_BIT && scl_i) begin
            // sample SDA while SCL high
            rxr[7 - bit_cnt] <= sda_i;
        end
    end

    // Detect START and STOP conditions on the bus (for BUSY flag)
    logic start_cond_seen, stop_cond_seen;
    // simple edge detection on sda while scl high
    logic sda_i_d, scl_i_d;
    always_ff @(posedge clk) begin
        sda_i_d <= sda_i;
        scl_i_d <= scl_i;
    end
    assign start_cond_seen = scl_i && scl_i_d && (sda_i_d && !sda_i); // falling edge of SDA while SCL high
    assign stop_cond_seen  = scl_i && scl_i_d && (!sda_i_d && sda_i); // rising edge of SDA while SCL high

    // --------------------------------------------------------------------
    // End of module
    // --------------------------------------------------------------------
endmodule
