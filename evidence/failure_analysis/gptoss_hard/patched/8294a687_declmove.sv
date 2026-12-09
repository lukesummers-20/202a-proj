/* verilator lint_off BLKANDNBLK */
module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);
    // ------------------------------------------------------------
    // Register definitions
    // ------------------------------------------------------------
    // SPCR – address 0
    typedef struct packed {
        logic [1:0] SPR;      // bits 1:0
        logic       CPHA;     // bit 2
        logic       CPOL;     // bit 3
        logic       MSTR;     // bit 4 – always reads 1
        logic       reserved; // bit 5
        logic       SPE;      // bit 6
        logic       SPIE;    // bit 7
    } spcr_t;
    spcr_t  spcr_reg, spcr_next;

    // SPSR – address 1 (status)
    typedef struct packed {
        logic       RFEMPTY; // bit 0
        logic       RFFULL;  // bit 1
        logic       WFEMPTY; // bit 2
        logic       WFFULL;  // bit 3
        logic [1:0] zero;    // bits 4,5 – always 0
        logic       WCOL;   // bit 6
        logic       SPIF;   // bit 7
    } spsr_t;
    spsr_t  spsr_reg, spsr_next;

    // SPER – address 3
    typedef struct packed {
        logic [1:0] ESPR;   // bits 7:6
        logic [3:0] reserved;// bits 5:2
        logic [1:0] ICNT;   // bits 1:0
    } sper_t;
    sper_t  sper_reg, sper_next;

    // ------------------------------------------------------------
    // FIFO definitions – 4‑entry each
    // ------------------------------------------------------------
    localparam FIFO_DEPTH = 4;
    localparam FIFO_PTRW  = $clog2(FIFO_DEPTH);

    // write FIFO (master out)
    logic [7:0]                 wf_mem [FIFO_DEPTH];
    logic [FIFO_PTRW-1:0]       wf_rptr, wf_wptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] wf_cnt; // 0‑4

    // read FIFO (master in)
    logic [7:0]                 rf_mem [FIFO_DEPTH];
    logic [FIFO_PTRW-1:0]       rf_rptr, rf_wptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rf_cnt; // 0‑4

    // ------------------------------------------------------------
    // Bus interface – simple single‑cycle ACK FSM
    // ------------------------------------------------------------
    typedef enum logic [1:0] {B_IDLE, B_RESP} bus_state_t;
    bus_state_t bus_state, bus_next;

    logic [1:0] bus_adr_q;
    logic       bus_we_q;
    logic [7:0] bus_dat_q;

    // ------------------------------------------------------------
    // SPI clock generation (rate code)
    // ------------------------------------------------------------
    typedef enum logic [3:0] {RC_0,RC_1,RC_2,RC_3,RC_4,RC_5,RC_6,RC_7,
                             RC_8,RC_9,RC_A,RC_B} rate_code_t;
    rate_code_t rate_code;
    logic [12:0] half_period; // max 4096/2 = 2048, needs 13 bits

    // counter for clk cycles inside a half‑period
    logic [12:0] half_cnt;
    logic        sck_int;      // internal toggling reg (0/1)
    logic        sck_int_q;    // previous value

    // ------------------------------------------------------------
    // Transfer state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {T_IDLE, T_ACTIVE} trans_state_t;
    trans_state_t trans_state, trans_next;

    logic [7:0] shift_out; // byte being transmitted
    logic [7:0] shift_in;  // byte being received
    logic [2:0] bit_cnt;   // 0‑7
    logic       load_next; // flag to start new byte next cycle

    // block counter for SPIF (ICNT+1 transfers)
    logic [2:0] blk_cnt;   // enough for up to 8 transfers (ICNT max 3)

    // ------------------------------------------------------------
    // Rate code to half‑period conversion
    // ------------------------------------------------------------
    function automatic logic [12:0] rc_to_half (input rate_code_t rc);
        case (rc)
            RC_0:   rc_to_half = 13'd1;   // full period =2, half =1
            RC_1:   rc_to_half = 13'd2;   // period 4
            RC_2:   rc_to_half = 13'd4;   // 8
            RC_3:   rc_to_half = 13'd16;  // 32
            RC_4:   rc_to_half = 13'd32;  // 64
            RC_5:   rc_to_half = 13'd8;   // 16
            RC_6:   rc_to_half = 13'd64;  // 128
            RC_7:   rc_to_half = 13'd128; // 256
            RC_8:   rc_to_half = 13'd256; // 512
            RC_9:   rc_to_half = 13'd512; // 1024
            RC_A:   rc_to_half = 13'd1024;// 2048
            RC_B:   rc_to_half = 13'd2048;// 4096
            default: rc_to_half = 13'd1;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Register read mux
    // ------------------------------------------------------------
    always_comb begin
        dat_o = 8'hxx;
        unique case (bus_adr_q)
            2'd0: begin // SPCR – remember MSTR reads 1
                dat_o = {spcr_reg.SPIE,
                         spcr_reg.SPE,
                         spcr_reg.reserved,
                         1'b1,               // MSTR forced 1
                         spcr_reg.CPOL,
                         spcr_reg.CPHA,
                         spcr_reg.SPR};
            end
            2'd1: begin // SPSR – assemble bits low→high
                dat_o = {spcr_reg.SPIE, // bit7 ignored, reads 0
                         spcr_reg.SPE,  // bit6 ignored, reads 0
                         spsr_reg.WCOL,
                         spsr_reg.zero,
                         spsr_reg.WFFULL,
                         spsr_reg.WFEMPTY,
                         spsr_reg.RFFULL,
                         spsr_reg.RFEMPTY};
                // reorder to match bit0 first order:
                // bit0 RFEMPTY, bit1 RFFULL, bit2 WFEMPTY, bit3 WFFULL,
                // bit4 zero, bit5 zero, bit6 WCOL, bit7 SPIF
                dat_o = {spsr_reg.SPIF,
                         spsr_reg.WCOL,
                         spsr_reg.zero,
                         spsr_reg.WFFULL,
                         spsr_reg.WFEMPTY,
                         spsr_reg.RFFULL,
                         spsr_reg.RFEMPTY,
                         1'b0}; // placeholder (will be overwritten)
                // simpler: build directly per spec
                dat_o = {spsr_reg.SPIF,
                         spsr_reg.WCOL,
                         2'b00,
                         spsr_reg.WFFULL,
                         spsr_reg.WFEMPTY,
                         spsr_reg.RFFULL,
                         spsr_reg.RFEMPTY};
            end
            2'd2: begin // SPDR – read from read FIFO
                if (rf_cnt != 0) dat_o = rf_mem[rf_rptr];
                else            dat_o = 8'h00;
            end
            2'd3: begin // SPER
                dat_o = {sper_reg.ESPR,
                         sper_reg.reserved,
                         sper_reg.ICNT};
            end
            default: dat_o = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // Bus FSM – generate ack_o and capture request
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            bus_state   <= B_IDLE;
            ack_o       <= 1'b0;
            bus_adr_q   <= 2'd0;
            bus_we_q    <= 1'b0;
            bus_dat_q   <= 8'h00;
        end else begin
            bus_state <= bus_next;
            ack_o     <= (bus_next == B_RESP);
            if (bus_state == B_IDLE && cyc_i && stb_i) begin
                bus_adr_q <= adr_i;
                bus_we_q  <= we_i;
                bus_dat_q <= dat_i;
            end
        end
    end

    // next state logic
    always_comb begin
        bus_next = bus_state;
        unique case (bus_state)
            B_IDLE: if (cyc_i && stb_i) bus_next = B_RESP;
            B_RESP: bus_next = B_IDLE;
            default: bus_next = B_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Register write handling (executed in response state)
    // ------------------------------------------------------------
    logic   leading_edge; // moved decl
    logic   trailing_edge; // moved decl
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // reset values
            spcr_reg <= '{SPR:2'b00, CPHA:1'b0, CPOL:1'b0, MSTR:1'b1,
                         reserved:1'b0, SPE:1'b0, SPIE:1'b0};
            spsr_reg <= '{RFEMPTY:1'b1, RFFULL:1'b0,
                         WFEMPTY:1'b1, WFFULL:1'b0,
                         zero:2'b00, WCOL:1'b0, SPIF:1'b0};
            sper_reg <= '{ESPR:2'b00, reserved:4'b0000, ICNT:2'b00};

            // FIFO resets
            wf_rptr  <= '0; wf_wptr <= '0; wf_cnt <= 0;
            rf_rptr  <= '0; rf_wptr <= '0; rf_cnt <= 0;

            // SPI engine resets
            trans_state <= T_IDLE;
            half_cnt    <= 0;
            sck_int     <= 1'b0;
            sck_int_q   <= 1'b0;
            blk_cnt     <= 0;
        end else begin
            // default: hold values
            spcr_reg <= spcr_next;
            spsr_reg <= spsr_next;
            sper_reg <= sper_next;

            // --------------------------------------------------------
            // Write handling
            // --------------------------------------------------------
            if (bus_state == B_RESP && bus_we_q) begin
                unique case (bus_adr_q)
                    2'd0: begin // SPCR write (ignore MSTR)
                        spcr_next = spcr_reg;
                        spcr_next.SPR      = bus_dat_q[1:0];
                        spcr_next.CPHA     = bus_dat_q[2];
                        spcr_next.CPOL     = bus_dat_q[3];
                        // MSTR forced read‑only, ignore write bit4
                        spcr_next.reserved = bus_dat_q[5];
                        spcr_next.SPE      = bus_dat_q[6];
                        spcr_next.SPIE     = bus_dat_q[7];
                    end
                    2'd1: begin // SPSR clear bits
                        spsr_next = spsr_reg;
                        if (bus_dat_q[7]) spsr_next.SPIF = 1'b0; // clear
                        if (bus_dat_q[6]) spsr_next.WCOL = 1'b0; // clear
                    end
                    2'd2: begin // SPDR write – push to write FIFO
                        if (wf_cnt < FIFO_DEPTH) begin
                            wf_mem[wf_wptr] <= bus_dat_q;
                            wf_wptr <= wf_wptr + 1'b1;
                            wf_cnt  <= wf_cnt + 1'b1;
                        end else begin
                            spsr_next.WCOL <= 1'b1; // collision
                        end
                    end
                    2'd3: begin // SPER write
                        sper_next = sper_reg;
                        sper_next.ESPR     = bus_dat_q[7:6];
                        sper_next.reserved = bus_dat_q[5:2];
                        sper_next.ICNT     = bus_dat_q[1:0];
                    end
                    default: ; // nothing
                endcase
            end

            // --------------------------------------------------------
            // Update status bits that reflect FIFO state
            // --------------------------------------------------------
            spsr_next.WFEMPTY = (wf_cnt == 0);
            spsr_next.WFFULL  = (wf_cnt == FIFO_DEPTH);
            spsr_next.RFEMPTY = (rf_cnt == 0);
            spsr_next.RFFULL  = (rf_cnt == FIFO_DEPTH);
            // zero bits always 0
            spsr_next.zero    = 2'b00;

            // --------------------------------------------------------
            // SPI clock / transfer engine
            // --------------------------------------------------------
            // Rate code composition
            rate_code = rate_code_t'({sper_reg.ESPR, spcr_reg.SPR}); // 4‑bit code
            half_period = rc_to_half(rate_code);

            // capture previous sck for edge detection
            sck_int_q <= sck_int;

            // default keep current state
            trans_state <= trans_next;

            // --------------------------------------------------------
            // Transfer state machine
            // --------------------------------------------------------
            case (trans_state)
                T_IDLE: begin
                    if (spcr_reg.SPE && wf_cnt != 0) begin
                        // start new transfer
                        shift_out <= wf_mem[wf_rptr];
                        wf_rptr   <= wf_rptr + 1'b1;
                        wf_cnt    <= wf_cnt - 1'b1;
                        shift_in  <= 8'h00;
                        bit_cnt   <= 3'd0;
                        // preload MOSI for CPHA=0, otherwise will be set later
                        if (spcr_reg.CPHA == 1'b0)
                            mosi_o <= wf_mem[wf_rptr][7];
                        else
                            mosi_o <= 1'b0;
                        // init sck generator
                        half_cnt  <= half_period - 1'b1;
                        sck_int   <= spcr_reg.CPOL; // idle level
                        trans_next <= T_ACTIVE;
                        load_next <= 1'b0;
                    end else begin
                        // stay idle, force sck_o low when disabled
                        sck_int <= 1'b0;
                    end
                end
                T_ACTIVE: begin
                    // countdown half period
                    if (half_cnt == 0) begin
                        // toggle sck
                        sck_int <= ~sck_int;
                        half_cnt <= half_period - 1'b1;

                        // edge detection
                        leading_edge  = (sck_int_q == spcr_reg.CPOL) && (sck_int != spcr_reg.CPOL);
                        trailing_edge = (sck_int_q != spcr_reg.CPOL) && (sck_int == spcr_reg.CPOL);

                        // ------- Leading edge actions -------
                        if (leading_edge) begin
                            if (spcr_reg.CPHA == 1'b1) begin
                                // output current bit
                                mosi_o <= shift_out[7 - bit_cnt];
                            end
                        end

                        // ------- Trailing edge actions -------
                        if (trailing_edge) begin
                            // sample MISO
                            shift_in[7 - bit_cnt] <= miso_i;
                            // advance bit counter
                            if (bit_cnt == 3'd7) begin
                                // transfer complete
                                // push received byte to read FIFO if space
                                if (rf_cnt < FIFO_DEPTH) begin
                                    rf_mem[rf_wptr] <= shift_in;
                                    rf_wptr <= rf_wptr + 1'b1;
                                    rf_cnt  <= rf_cnt + 1'b1;
                                end
                                // update block counter for SPIF
                                blk_cnt <= blk_cnt + 1'b1;
                                if (blk_cnt == sper_reg.ICNT) begin
                                    spsr_next.SPIF <= 1'b1;
                                    blk_cnt <= 3'd0;
                                end
                                // decide next action: start another byte if available
                                if (wf_cnt != 0 && spcr_reg.SPE) begin
                                    // load next byte immediately
                                    shift_out <= wf_mem[wf_rptr];
                                    wf_rptr   <= wf_rptr + 1'b1;
                                    wf_cnt    <= wf_cnt - 1'b1;
                                    shift_in  <= 8'h00;
                                    bit_cnt   <= 3'd0;
                                    // pre‑load MOSI for CPHA=0
                                    if (spcr_reg.CPHA == 1'b0)
                                        mosi_o <= wf_mem[wf_rptr][7];
                                    else
                                        mosi_o <= 1'b0;
                                    // stay in ACTIVE, half_cnt already set
                                end else begin
                                    // no more data – go idle
                                    trans_next <= T_IDLE;
                                    // ensure sck returns to idle level
                                    sck_int <= spcr_reg.CPOL;
                                end
                            end else begin
                                // not finished – next bit
                                bit_cnt <= bit_cnt + 1'b1;
                                // prepare MOSI for next bit (CPHA=0)
                                if (spcr_reg.CPHA == 1'b0) begin
                                    mosi_o <= shift_out[7 - (bit_cnt + 1'b1)];
                                end
                            end
                        end
                    end else begin
                        half_cnt <= half_cnt - 1'b1;
                    end
                end
                default: trans_next = T_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    // sck_o: 0 when core disabled, otherwise internal sck when enabled
    assign sck_o = spcr_reg.SPE ? sck_int : 1'b0;

    // inta_o: one‑cycle delayed version of (SPIE && SPIF)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else        inta_o <= spcr_reg.SPIE && spsr_reg.SPIF;
    end

    // ------------------------------------------------------------
    // Reset default assignments for next‑state logic
    // ------------------------------------------------------------
    // default assignments to avoid latches
    always_comb begin
        spcr_next = spcr_reg;
        spsr_next = spsr_reg;
        sper_next = sper_reg;
        trans_next = trans_state;
    end

endmodule
