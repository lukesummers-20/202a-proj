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
    // SPCR – control register
    typedef struct packed {
        logic [1:0] SPR;      // bits 1:0 – rate lower half
        logic       CPHA;     // bit    2
        logic       CPOL;     // bit    3
        logic       MSTR;     // bit    4 – always reads 1
        logic       reserved; // bit    5 – stored but ignored
        logic       SPE;      // bit    6 – SPI enable
        logic       SPIE;     // bit    7 – interrupt enable
    } spcr_t;
    spcr_t spcr_reg;

    // SPSR – status register
    typedef struct packed {
        logic       RFEMPTY; // bit 7
        logic       RFFULL; // bit 6
        logic       WFEMPTY; // bit 5
        logic       WFFULL; // bit 4
        logic [1:0] ZEROS;   // bits 3:2 – always 0
        logic       WCOL;    // bit 1 – write collision
        logic       SPIF;    // bit 0 – interrupt flag
    } spsr_t;
    spsr_t spsr_reg;

    // SPER – extension register
    typedef struct packed {
        logic [1:0] ESPR;    // bits 7:6 – rate upper half
        logic [3:0] reserved; // bits 5:2 – stored but ignored
        logic [1:0] ICNT;    // bits 1:0 – interrupt block size‑1
    } sper_t;
    sper_t sper_reg;

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry each)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    typedef logic [7:0] byte_t;

    // write FIFO
    byte_t  wfifo[FIFO_DEPTH];
    logic [$clog2(FIFO_DEPTH):0] wf_cnt;
    logic [$clog2(FIFO_DEPTH)-1:0] wf_wr_ptr, wf_rd_ptr;

    // read FIFO
    byte_t  rfifo[FIFO_DEPTH];
    logic [$clog2(FIFO_DEPTH):0] rf_cnt;
    logic [$clog2(FIFO_DEPTH)-1:0] rf_wr_ptr, rf_rd_ptr;

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_RUNNING} state_t;
    state_t cur_state, nxt_state;

    logic [7:0] shifter_out;   // bits to shift out
    logic [7:0] shifter_in;    // received bits
    logic [3:0] bit_cnt;       // bits remaining (8 → 0)
    logic [15:0] half_period_cnt; // half‑period counter (clk_i cycles)
    logic [15:0] half_period_val; // pre‑computed half‑period
    logic        sck_level;    // current level of sck_o (internal)

    // ------------------------------------------------------------
    // Helper functions
    // ------------------------------------------------------------
    function automatic int get_full_period(input logic [3:0] code);
        case (code)
            4'b0000: get_full_period = 2;
            4'b0001: get_full_period = 4;
            4'b0010: get_full_period = 8;
            4'b0011: get_full_period = 32;
            4'b0100: get_full_period = 64;
            4'b0101: get_full_period = 16;
            4'b0110: get_full_period = 128;
            4'b0111: get_full_period = 256;
            4'b1000: get_full_period = 512;
            4'b1001: get_full_period = 1024;
            4'b1010: get_full_period = 2048;
            4'b1011: get_full_period = 4096;
            default: get_full_period = 2;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Bus interface
    // ------------------------------------------------------------
    // single‑cycle acknowledge
    logic request;
    assign request = cyc_i && stb_i && !ack_o;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) ack_o <= 1'b0;
        else if (request) ack_o <= 1'b1;
        else               ack_o <= 1'b0;
    end

    // read‑data register (holds value during ack)
    logic [7:0] read_data;
    always_comb begin
        unique case (adr_i)
            2'd0: // SPCR
                read_data = {spcr_reg.SPIE, spcr_reg.SPE, spcr_reg.reserved,
                             spcr_reg.MSTR, spcr_reg.CPOL, spcr_reg.CPHA,
                             spcr_reg.SPR};
            2'd1: // SPSR
                read_data = {spsr_reg.RFEMPTY, spsr_reg.RFFULL,
                             spsr_reg.WFEMPTY, spsr_reg.WFFULL,
                             spsr_reg.ZEROS, spsr_reg.WCOL, spsr_reg.SPIF};
            2'd2: // SPDR (read from read‑FIFO)
                read_data = (rf_cnt != 0) ? rfifo[rf_rd_ptr] : 8'h00;
            2'd3: // SPER
                read_data = {sper_reg.ESPR, sper_reg.reserved, sper_reg.ICNT};
            default: read_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) dat_o <= 8'h00;
        else if (request && !we_i) dat_o <= read_data;
    end

    // ------------------------------------------------------------
    // Register write handling
    // ------------------------------------------------------------
    // write to SPCR
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= '{SPR:2'b00, CPHA:1'b0, CPOL:1'b0,
                         MSTR:1'b1, reserved:1'b0,
                         SPE:1'b0, SPIE:1'b0};
        end else if (request && we_i && adr_i == 2'd0) begin
            spcr_reg.SPR      <= dat_i[1:0];
            spcr_reg.CPHA     <= dat_i[2];
            spcr_reg.CPOL     <= dat_i[3];
            // MSTR is read‑only 1, ignore write
            spcr_reg.reserved <= dat_i[5];
            spcr_reg.SPE      <= dat_i[6];
            spcr_reg.SPIE     <= dat_i[7];
        end
    end

    // write to SPSR – only clear flags when a 1 is written
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spsr_reg.WCOL <= 1'b0;
            spsr_reg.SPIF <= 1'b1; // reset value 0x05 → SPIF=1
        end else if (request && we_i && adr_i == 2'd1) begin
            if (dat_i[7]) spsr_reg.SPIF <= 1'b0;
            if (dat_i[6]) spsr_reg.WCOL <= 1'b0;
        end
    end

    // write to SPDR – push to write FIFO, set WCOL on overflow
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wf_cnt      <= 0;
            wf_wr_ptr   <= 0;
            wf_rd_ptr   <= 0;
            spsr_reg.WCOL <= 1'b0;
        end else if (request && we_i && adr_i == 2'd2) begin
            if (spcr_reg.SPE) begin // only accept when SPI enabled
                if (wf_cnt < FIFO_DEPTH) begin
                    wfifo[wf_wr_ptr] <= dat_i;
                    wf_wr_ptr <= wf_wr_ptr + 1;
                    wf_cnt    <= wf_cnt + 1;
                end else begin
                    spsr_reg.WCOL <= 1'b1; // collision
                end
            end
        end else if (spcr_reg.SPE == 1'b0) begin
            // when disabled, FIFO is cleared
            wf_cnt    <= 0;
            wf_wr_ptr <= 0;
            wf_rd_ptr <= 0;
        end
    end

    // write to SPER
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            sper_reg <= '{ESPR:2'b00, reserved:4'b0000, ICNT:2'b00};
        end else if (request && we_i && adr_i == 2'd3) begin
            sper_reg.ESPR    <= dat_i[7:6];
            sper_reg.reserved<= dat_i[5:2];
            sper_reg.ICNT    <= dat_i[1:0];
        end
    end

    // read from SPDR – pop read FIFO
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rf_cnt      <= 0;
            rf_wr_ptr   <= 0;
            rf_rd_ptr   <= 0;
        end else if (request && !we_i && adr_i == 2'd2) begin
            if (rf_cnt != 0) begin
                rf_rd_ptr <= rf_rd_ptr + 1;
                rf_cnt    <= rf_cnt - 1;
            end
        end else if (spcr_reg.SPE == 1'b0) begin
            // when disabled, read FIFO cleared
            rf_cnt    <= 0;
            rf_wr_ptr <= 0;
            rf_rd_ptr <= 0;
        end
    end

    // ------------------------------------------------------------
    // Status flag updates (FIFO flags, etc.)
    // ------------------------------------------------------------
    always_comb begin
        // write FIFO status
        spsr_reg.WFEMPTY = (wf_cnt == 0);
        spsr_reg.WFFULL  = (wf_cnt == FIFO_DEPTH);
        // read FIFO status
        spsr_reg.RFEMPTY = (rf_cnt == 0);
        spsr_reg.RFFULL  = (rf_cnt == FIFO_DEPTH);
        spsr_reg.ZEROS   = 2'b00;
    end

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    // Compute full period from rate code
    logic [3:0] rate_code;
    assign rate_code = {sper_reg.ESPR, spcr_reg.SPR};

    // half‑period value (clk cycles)
    always_comb begin
        int full = get_full_period(rate_code);
        half_period_val = full >> 1; // full is even for all legal codes
    end

    // Main FSM
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            cur_state       <= ST_IDLE;
            sck_o           <= 1'b0;
            sck_level       <= 1'b0;
            mosi_o          <= 1'b0;
            shifter_out     <= 8'h00;
            shifter_in      <= 8'h00;
            bit_cnt         <= 0;
            half_period_cnt <= 0;
            // interrupt block counter
            spsr_reg.SPIF   <= 1'b1; // reset value
            // other flags cleared above
        end else begin
            // default: stay in current state
            cur_state = cur_state;
            // --------------------------------------------------------
            // IDLE state – start a new transfer when possible
            // --------------------------------------------------------
            if (cur_state == ST_IDLE) begin
                sck_o   <= spcr_reg.CPOL; // idle level
                sck_level <= spcr_reg.CPOL;
                if (spcr_reg.SPE && wf_cnt != 0) begin
                    // load next byte from write FIFO
                    shifter_out <= wfifo[wf_rd_ptr];
                    wf_rd_ptr   <= wf_rd_ptr + 1;
                    wf_cnt      <= wf_cnt - 1;
                    // preload MOSI with MSB
                    mosi_o      <= wfifo[wf_rd_ptr][7];
                    bit_cnt     <= 4'd8;
                    // initialise half‑period counter
                    half_period_cnt <= half_period_val - 1;
                    cur_state   <= ST_RUNNING;
                end
            end else begin // ST_RUNNING
                // countdown half‑period
                if (half_period_cnt == 0) begin
                    // toggle SCK
                    sck_level <= ~sck_level;
                    sck_o     <= ~sck_o;
                    // Edge type
                    if (sck_level == spcr_reg.CPOL) begin
                        // leading edge (sck moves away from CPOL)
                        // CPHA=0: sample MISO now
                        if (spcr_reg.CPHA == 1'b0) begin
                            shifter_in[bit_cnt-1] <= miso_i;
                        end
                        // output next bit for CPHA=1 (already set on previous edge)
                        // after leading edge, shift for CPHA=0
                        if (spcr_reg.CPHA == 1'b0) begin
                            // advance to next bit
                            if (bit_cnt > 1) begin
                                mosi_o <= shifter_out[bit_cnt-2];
                            end else begin
                                mosi_o <= 1'b0;
                            end
                        end
                        // decrement counter on appropriate edge
                        if (spcr_reg.CPHA == 1'b0) begin
                            bit_cnt <= bit_cnt - 1;
                        end
                    end else begin
                        // trailing edge (sck returns to CPOL)
                        // CPHA=1: sample MISO now
                        if (spcr_reg.CPHA == 1'b1) begin
                            shifter_in[bit_cnt-1] <= miso_i;
                        end
                        // output next bit for CPHA=0 (already done)
                        // after trailing edge, shift for CPHA=1
                        if (spcr_reg.CPHA == 1'b1) begin
                            if (bit_cnt > 1) begin
                                mosi_o <= shifter_out[bit_cnt-2];
                            end else begin
                                mosi_o <= 1'b0;
                            end
                            bit_cnt <= bit_cnt - 1;
                        end
                    end
                    // reload counter for next half‑period
                    half_period_cnt <= half_period_val - 1;

                    // Transfer complete?
                    if (bit_cnt == 0) begin
                        // push received byte to read FIFO (if space)
                        if (rf_cnt < FIFO_DEPTH) begin
                            rfifo[rf_wr_ptr] <= shifter_in;
                            rf_wr_ptr        <= rf_wr_ptr + 1;
                            rf_cnt           <= rf_cnt + 1;
                        end
                        // block‑interrupt handling
                        // (ICNT+1) transfers generate SPIF
                        if ( (spsr_reg.SPIF == 1'b0) ) begin
                            // counting transfers
                            static int trans_counter;
                            trans_counter = trans_counter + 1;
                            if (trans_counter == (sper_reg.ICNT + 1)) begin
                                spsr_reg.SPIF   <= 1'b1;
                                trans_counter   = 0;
                            end
                        end
                        // return to idle
                        cur_state   <= ST_IDLE;
                        sck_o       <= spcr_reg.CPOL;
                        sck_level   <= spcr_reg.CPOL;
                        mosi_o      <= 1'b0;
                    end
                end else begin
                    half_period_cnt <= half_period_cnt - 1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Interrupt output (registered, one‑cycle delay allowed)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else       inta_o <= (spcr_reg.SPIE && spsr_reg.SPIF);
    end

endmodule
