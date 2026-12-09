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
    // Register definitions (bit 0 is LSB in diagrams)
    // ------------------------------------------------------------
    // SPCR – control register
    typedef struct packed {
        logic [1:0] spr;      // bits 0-1  (rate low)
        logic       cpha;     // bit 2
        logic       cpol;     // bit 3
        logic       mstr;     // bit 4 – reads 1, write ignored
        logic       resv;     // bit 5 – stored
        logic       spe;      // bit 6 – SPI enable
        logic       spie;     // bit 7 – interrupt enable
    } spcr_t;
    spcr_t spcr_q, spcr_d;

    // SPSR – status register
    typedef struct packed {
        logic       rfempty; // bit 0 – read FIFO empty
        logic       rffull;  // bit 1 – read FIFO full
        logic       wfempty; // bit 2 – write FIFO empty
        logic       wffull;  // bit 3 – write FIFO full
        logic [1:0] zero;    // bits 4-5 – always 0
        logic       wcol;   // bit 6 – write collision
        logic       spif;   // bit 7 – interrupt flag
    } spsr_t;
    spsr_t spsr_q, spsr_d;

    // SPER – extension register
    typedef struct packed {
        logic [1:0] espr;    // bits 0-1 – rate high
        logic [3:0] resv;    // bits 2-5 – stored
        logic [1:0] icnt;    // bits 6-7 – interrupt block size (ICNT)
    } sper_t;
    sper_t sper_q, sper_d;

    // ------------------------------------------------------------
    // FIFO definitions – 4‑entry depth
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W = 2; // 2 bits are enough for 0‑3

    // Write FIFO (master → slave)
    logic [7:0]             wfifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0]   wwr_ptr, wrd_ptr;
    logic [FIFO_PTR_W:0]    wcnt; // 0‑4

    // Read FIFO (slave → master)
    logic [7:0]             rfifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0]   rwr_ptr, rrd_ptr;
    logic [FIFO_PTR_W:0]    rcnt; // 0‑4

    // ------------------------------------------------------------
    // SPI transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] { IDLE, ACTIVE } state_t;
    state_t          spi_state_q, spi_state_d;

    logic [2:0]      bit_cnt_q, bit_cnt_d;   // 0‑7
    logic [7:0]      shift_out_q, shift_out_d;
    logic [7:0]      shift_in_q,  shift_in_d;

    // clock divider for sck generation
    logic [15:0]     div_cnt_q, div_cnt_d;   // enough for max period 4096
    logic            sck_int_q, sck_int_d;   // internal sck before idle handling

    // block counter for SPIF generation
    logic [2:0]      blk_cnt_q, blk_cnt_d;   // up to 7 (ICNT max 3)

    // ------------------------------------------------------------
    // Rate‑code to period (full period in clk_i cycles) lookup
    // ------------------------------------------------------------
    function automatic int period_from_code (input logic [3:0] code);
        case (code)
            4'd0 : period_from_code = 2;
            4'd1 : period_from_code = 4;
            4'd2 : period_from_code = 8;
            4'd3 : period_from_code = 32;
            4'd4 : period_from_code = 64;
            4'd5 : period_from_code = 16;
            4'd6 : period_from_code = 128;
            4'd7 : period_from_code = 256;
            4'd8 : period_from_code = 512;
            4'd9 : period_from_code = 1024;
            4'd10: period_from_code = 2048;
            4'd11: period_from_code = 4096;
            default: period_from_code = 2; // unused codes fallback
        endcase
    endfunction

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    int  period; // moved decl
    always_comb begin
        // default: hold registers
        spcr_d    = spcr_q;
        sper_d    = sper_q;
        spsr_d    = spsr_q;
        spi_state_d = spi_state_q;
        bit_cnt_d   = bit_cnt_q;
        shift_out_d = shift_out_q;
        shift_in_d  = shift_in_q;
        div_cnt_d   = div_cnt_q;
        sck_int_d   = sck_int_q;
        blk_cnt_d   = blk_cnt_q;

        // --------------------------------------------------------
        // Bus interface (ack generation)
        // --------------------------------------------------------
        dat_o = 8'h00;
        ack_o = 1'b0;

        // generate ack one cycle after request appears
        if (cyc_i && stb_i && !ack_o) begin
            ack_o = 1'b1;

            // ------- WRITE -------------------------------------------------
            if (we_i) begin
                unique case (adr_i)
                    2'b00: begin // SPCR
                        // write all bits except MSTR (bit4) which is forced 1 on read
                        spcr_d.spr   = dat_i[1:0];
                        spcr_d.cpha  = dat_i[2];
                        spcr_d.cpol  = dat_i[3];
                        spcr_d.resv  = dat_i[5];
                        spcr_d.spe   = dat_i[6];
                        spcr_d.spie  = dat_i[7];
                        // if SPE cleared, abort and reset FIFOs and flags
                        if (!spcr_d.spe) begin
                            wcnt   = 0;
                            rcnt   = 0;
                            wwr_ptr=0; wrd_ptr=0;
                            rwr_ptr=0; rrd_ptr=0;
                            spsr_d.wcol = 1'b0;
                            spsr_d.spif = 1'b0;
                            spi_state_d = IDLE;
                        end
                    end
                    2'b01: begin // SPSR – flag clear
                        if (dat_i[7]) spsr_d.spif = 1'b0; // clear SPIF
                        if (dat_i[6]) spsr_d.wcol = 1'b0; // clear WCOL
                    end
                    2'b10: begin // SPDR – write data byte
                        if (spcr_q.spe) begin
                            if (wcnt == FIFO_DEPTH) begin
                                // write collision
                                spsr_d.wcol = 1'b1;
                            end else begin
                                wfifo_mem[wwr_ptr] = dat_i;
                                wwr_ptr = wwr_ptr + 1'b1;
                                wcnt   = wcnt + 1'b1;
                            end
                        end
                    end
                    2'b11: begin // SPER
                        sper_d.espr = dat_i[1:0];
                        sper_d.resv = dat_i[5:2];
                        sper_d.icnt = dat_i[7:6];
                    end
                endcase
            end
            // ------- READ --------------------------------------------------
            else begin
                unique case (adr_i)
                    2'b00: begin // SPCR
                        dat_o = { spcr_q.spie,
                                  spcr_q.spe,
                                  spcr_q.resv,
                                  1'b1,                // MSTR reads as 1
                                  spcr_q.cpol,
                                  spcr_q.cpha,
                                  spcr_q.spr };
                    end
                    2'b01: begin // SPSR – compose flags
                        dat_o = { spsr_q.spif,
                                  spsr_q.wcol,
                                  2'b00,                // zero bits
                                  spsr_q.wffull,
                                  spsr_q.wfempty,
                                  spsr_q.rffull,
                                  spsr_q.rfempty };
                    end
                    2'b10: begin // SPDR – read from read FIFO
                        if (rcnt != 0) begin
                            dat_o = rfifo_mem[rrd_ptr];
                            rrd_ptr = rrd_ptr + 1'b1;
                            rcnt   = rcnt - 1'b1;
                        end else begin
                            dat_o = 8'h00;
                        end
                    end
                    2'b11: begin // SPER
                        dat_o = { sper_q.icnt,
                                  sper_q.resv,
                                  sper_q.espr };
                    end
                endcase
            end
        end

        // --------------------------------------------------------
        // Update status flag bits (derived from FIFO counters)
        // --------------------------------------------------------
        spsr_d.wfempty = (wcnt == 0);
        spsr_d.wffull  = (wcnt == FIFO_DEPTH);
        spsr_d.rfempty = (rcnt == 0);
        spsr_d.rffull  = (rcnt == FIFO_DEPTH);

        // --------------------------------------------------------
        // SPI engine – only run when enabled and a byte is available
        // --------------------------------------------------------
        if (!spcr_q.spe) begin
            // disabled – ensure idle outputs
            spi_state_d = IDLE;
            sck_int_d   = spcr_q.cpol; // idle level (will be forced 0 later)
        end else begin
            // enabled
            case (spi_state_q)
                IDLE: begin
                    if (wcnt != 0) begin
                        // start new transfer
                        spi_state_d = ACTIVE;
                        // load shift registers
                        shift_out_d = wfifo_mem[wrd_ptr];
                        wrd_ptr = wrd_ptr + 1'b1;
                        wcnt    = wcnt - 1'b1; // remove from write FIFO
                        bit_cnt_d = 3'd7;
                        shift_in_d = 8'h00;
                        // initialise divider with half‑period
                        period = period_from_code({sper_q.espr, spcr_q.spr});
                        div_cnt_d = (period >> 1) - 1; // half period count
                        sck_int_d = spcr_q.cpol; // start from idle level
                    end
                end
                ACTIVE: begin
                    if (div_cnt_q == 0) begin
                        // toggle SCK
                        sck_int_d = ~sck_int_q;

                        // Determine leading / trailing based on previous level
                        // previous = sck_int_q ; now = sck_int_d
                        // Leading edge = transition away from idle (CPOL)
                        if (sck_int_q == spcr_q.cpol) begin
                            // leading edge
                            if (spcr_q.cpha == 1'b0) begin
                                // sample MISO
                                shift_in_d[bit_cnt_q] = miso_i;
                            end else begin
                                // output MOSI (value already set combinational)
                            end
                        end else begin
                            // trailing edge
                            if (spcr_q.cpha == 1'b0) begin
                                // output MOSI
                                // (mosi_o is driven combinational below)
                            end else begin
                                // sample MISO
                                shift_in_d[bit_cnt_q] = miso_i;
                            end
                            // after trailing edge, move to next bit
                            if (bit_cnt_q == 0) begin
                                // transfer complete
                                // push received byte into read FIFO (if space)
                                if (rcnt != FIFO_DEPTH) begin
                                    rfifo_mem[rwr_ptr] = shift_in_d;
                                    rwr_ptr = rwr_ptr + 1'b1;
                                    rcnt   = rcnt + 1'b1;
                                end
                                // set SPIF after block count
                                if (!spsr_q.spif) begin
                                    if (blk_cnt_q == (sper_q.icnt)) begin
                                        spsr_d.spif = 1'b1;
                                        blk_cnt_d   = 3'd0;
                                    end else begin
                                        blk_cnt_d = blk_cnt_q + 1'b1;
                                    end
                                end
                                // return to idle – next iteration will start next byte if any
                                spi_state_d = IDLE;
                            end else begin
                                bit_cnt_d = bit_cnt_q - 1'b1;
                            end
                        end
                        // reload divider for next half‑period
                        period = period_from_code({sper_q.espr, spcr_q.spr});
                        div_cnt_d = (period >> 1) - 1;
                    end else begin
                        div_cnt_d = div_cnt_q - 1'b1;
                    end
                end
                default: spi_state_d = IDLE;
            endcase
        end

        // --------------------------------------------------------
        // Output assignments (combinational)
        // --------------------------------------------------------
        // MOSI – driven when transfer active, else 0
        if (spi_state_q == ACTIVE) begin
            mosi_o = shift_out_q[bit_cnt_q];
        end else begin
            mosi_o = 1'b0;
        end

        // SCK output – disabled when SPE=0, otherwise follow internal generator
        if (!spcr_q.spe) begin
            sck_o = 1'b0;   // forced low while disabled (spec)
        end else begin
            sck_o = sck_int_q;
        end

        // Interrupt request
        inta_o = spsr_q.spif && spcr_q.spie;

    end

    // ------------------------------------------------------------
    // Sequential logic – registers and state updates
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // asynchronous reset – set defaults
            spcr_q = '{spr:2'b00, cpha:1'b0, cpol:1'b0,
                      mstr:1'b1, resv:1'b0, spe:1'b0, spie:1'b0};
            sper_q = '{espr:2'b00, resv:4'b0000, icnt:2'b00};
            spsr_q = '{rfempty:1'b1, rffull:1'b0,
                      wfempty:1'b1, wffull:1'b0,
                      zero:2'b00, wcol:1'b0, spif:1'b0};
            // FIFO pointers and counters
            wwr_ptr = 0; wrd_ptr = 0; wcnt = 0;
            rwr_ptr = 0; rrd_ptr = 0; rcnt = 0;
            // SPI engine
            spi_state_q   = IDLE;
            bit_cnt_q     = 3'd0;
            shift_out_q   = 8'h00;
            shift_in_q    = 8'h00;
            div_cnt_q     = 16'd0;
            sck_int_q     = 1'b0;
            blk_cnt_q     = 3'd0;
            // bus
            ack_o         = 1'b0;
            dat_o         = 8'h00;
        end else begin
            // registers
            spcr_q      <= spcr_d;
            sper_q      <= sper_d;
            spsr_q      <= spsr_d;
            // FIFO counters and pointers already updated in combinational block
            wcnt        <= wcnt;
            rcnt        <= rcnt;
            wwr_ptr     <= wwr_ptr;
            wrd_ptr     <= wrd_ptr;
            rwr_ptr     <= rwr_ptr;
            rrd_ptr     <= rrd_ptr;
            // SPI engine registers
            spi_state_q <= spi_state_d;
            bit_cnt_q   <= bit_cnt_d;
            shift_out_q <= shift_out_d;
            shift_in_q  <= shift_in_d;
            div_cnt_q   <= div_cnt_d;
            sck_int_q   <= sck_int_d;
            blk_cnt_q   <= blk_cnt_d;
            // bus ack
            // ack_o already assigned combinationally
        end
    end

endmodule
