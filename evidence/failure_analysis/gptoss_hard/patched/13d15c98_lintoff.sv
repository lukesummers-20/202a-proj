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
    // SPCR – control register
    logic [7:0] spcr_reg;
    // bits: 7 SPIE, 6 SPE, 5 RESV, 4 MSTR (read‑only 1), 3 CPOL, 2 CPHA, 1:0 SPR
    assign spcr_reg[4] = 1'b1;                     // MSTR always reads 1

    // SPER – extension register
    logic [7:0] sper_reg;
    // bits: 7:6 ICNT, 5:2 RESV, 1:0 ESPR

    // Status bits
    logic       spif;        // interrupt flag
    logic       wcol;        // write collision flag

    // ------------------------------------------------------------
    // FIFO implementation (4‑entry depth)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W = 2; // 2 bits to address 4 entries

    // Write FIFO
    logic [7:0]  wfifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] wfifo_wptr, wfifo_rptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] wfifo_cnt; // 0‑4

    // Read FIFO
    logic [7:0]  rfifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] rfifo_wptr, rfifo_rptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rfifo_cnt; // 0‑4

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ACTIVE
    } state_t;

    state_t        cur_state, nxt_state;

    // shift registers
    logic [7:0]    shift_out;
    logic [7:0]    shift_in;
    logic [2:0]    bit_cnt;            // 0‑7 (counts down)
    logic          sck_reg;            // internal sck before output
    logic          sck_toggle;         // toggles each half‑period

    // Rate handling
    logic [3:0]    rate_code;          // {ESPR, SPR}
    logic [12:0]   period_clks;        // full sck period in clk cycles (max 4096)
    logic [12:0]   half_period;        // period/2
    logic [12:0]   half_cnt;           // down‑counter for half‑period timing

    // ----------------------------------------------------------------
    // Asynchronous reset (active low)
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // registers
            spcr_reg    <= 8'h10;          // reset value
            sper_reg    <= 8'h00;
            spif        <= 1'b0;
            wcol        <= 1'b0;

            // FIFO pointers / counters
            wfifo_wptr  <= '0;
            wfifo_rptr  <= '0;
            wfifo_cnt   <= '0;
            rfifo_wptr  <= '0;
            rfifo_rptr  <= '0;
            rfifo_cnt   <= '0;

            // transfer engine
            cur_state   <= ST_IDLE;
            sck_reg     <= 1'b0;
            half_cnt    <= '0;
            shift_out   <= '0;
            shift_in    <= '0;
            bit_cnt     <= '0;

            // acknowledge & output
            ack_o       <= 1'b0;
            dat_o       <= 8'h00;
            inta_o      <= 1'b0;
            sck_o       <= 1'b0;
            mosi_o      <= 1'b0;
        end else begin
            // --------------------------------------------------------
            // Bus interface – single‑cycle acknowledge (rule B1,B2,B3)
            // --------------------------------------------------------
            // generate a one‑cycle ack when access appears
            ack_o <= cyc_i && stb_i && !ack_o;

            // read data path – capture on ack
            if (ack_o && !we_i) begin
                unique case (adr_i)
                    2'd0: dat_o <= spcr_reg;
                    2'd1: dat_o <= {spif, wcol, 2'b00,
                                   (wfifo_cnt == FIFO_DEPTH), (wfifo_cnt == 0),
                                   (rfifo_cnt == FIFO_DEPTH), (rfifo_cnt == 0)};
                    2'd2: begin
                        // read from read FIFO (pop)
                        if (rfifo_cnt != 0) begin
                            dat_o <= rfifo_mem[rfifo_rptr];
                            rfifo_rptr <= rfifo_rptr + 1'b1;
                            rfifo_cnt  <= rfifo_cnt - 1'b1;
                        end else begin
                            dat_o <= 8'h00; // undefined, never occurs per spec
                        end
                    end
                    2'd3: dat_o <= sper_reg;
                    default: dat_o <= 8'h00;
                endcase
            end

            // --------------------------------------------------------
            // Register write handling (Rule B4)
            // --------------------------------------------------------
            if (cyc_i && stb_i && we_i && !ack_o) begin
                unique case (adr_i)
                    2'd0: begin
                        // SPCR – write; bit4 forced to 1
                        spcr_reg[7:5] <= dat_i[7:5];
                        spcr_reg[4]   <= 1'b1;
                        spcr_reg[3:0] <= dat_i[3:0];
                    end
                    2'd1: begin
                        // SPSR – only clear bits
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin
                        // SPDR – write to write FIFO if enabled
                        if (spcr_reg[6]) begin // SPE = 1
                            if (wfifo_cnt < FIFO_DEPTH) begin
                                wfifo_mem[wfifo_wptr] <= dat_i;
                                wfifo_wptr <= wfifo_wptr + 1'b1;
                                wfifo_cnt  <= wfifo_cnt + 1'b1;
                            end else begin
                                wcol <= 1'b1; // collision
                            end
                        end
                    end
                    2'd3: begin
                        // SPER – write whole register
                        sper_reg <= dat_i;
                    end
                endcase
            end

            // --------------------------------------------------------
            // Core enable/disable handling
            // --------------------------------------------------------
            if (spcr_reg[6] == 1'b0) begin // SPE = 0
                // abort any on‑going transfer
                cur_state   <= ST_IDLE;
                sck_reg     <= 1'b0;          // sck_o forced low
                sck_o       <= 1'b0;
                // clear FIFOs and status flags
                wfifo_cnt   <= 0;
                rfifo_cnt   <= 0;
                wfifo_rptr  <= 0;
                wfifo_wptr  <= 0;
                rfifo_rptr  <= 0;
                rfifo_wptr  <= 0;
                spif        <= 1'b0;
                wcol        <= 1'b0;
                // reset transfer engine counters
                half_cnt    <= 0;
                bit_cnt     <= 0;
            end else begin
                // ----------------------------------------------------------------
                // Rate code handling – compute period (clk cycles per full sck)
                // ----------------------------------------------------------------
                rate_code   = {sper_reg[7:6], spcr_reg[1:0]};
                unique case (rate_code)
                    4'b0000: period_clks = 13'd2;
                    4'b0001: period_clks = 13'd4;
                    4'b0010: period_clks = 13'd8;
                    4'b0011: period_clks = 13'd32;
                    4'b0100: period_clks = 13'd64;
                    4'b0101: period_clks = 13'd16;
                    4'b0110: period_clks = 13'd128;
                    4'b0111: period_clks = 13'd256;
                    4'b1000: period_clks = 13'd512;
                    4'b1001: period_clks = 13'd1024;
                    4'b1010: period_clks = 13'd2048;
                    4'b1011: period_clks = 13'd4096;
                    default: period_clks = 13'd2; // never used per spec
                endcase
                half_period = period_clks >> 1; // always integer

                // ----------------------------------------------------------------
                // Transfer state machine
                // ----------------------------------------------------------------
                nxt_state = cur_state;
                case (cur_state)
                    ST_IDLE: begin
                        // idle sck at CPOL
                        sck_reg <= spcr_reg[3]; // CPOL
                        // start a new transfer if FIFO not empty
                        if (wfifo_cnt != 0) begin
                            // pop write FIFO
                            shift_out <= wfifo_mem[wfifo_rptr];
                            wfifo_rptr <= wfifo_rptr + 1'b1;
                            wfifo_cnt  <= wfifo_cnt - 1'b1;
                            // init counters
                            bit_cnt   <= 3'd7;
                            shift_in  <= 8'h00;
                            half_cnt  <= half_period - 1'b1;
                            nxt_state <= ST_ACTIVE;
                        end
                    end
                    ST_ACTIVE: begin
                        // count half‑periods
                        if (half_cnt == 0) begin
                            // toggle sck
                            sck_reg <= ~sck_reg;
                            half_cnt <= half_period - 1'b1;

                            // determine edge type
                            // leading edge when sck moves away from CPOL
                            if (sck_reg != spcr_reg[3]) begin
                                // we have just arrived at CPOL (trailing edge)
                                if (!spcr_reg[2]) begin // CPHA = 0
                                    // sample MISO
                                    shift_in[bit_cnt] <= miso_i;
                                    // after trailing edge, move to next bit or finish
                                    if (bit_cnt == 0) begin
                                        // transfer finished
                                        nxt_state <= ST_IDLE;
                                        // push received byte into read FIFO
                                        if (rfifo_cnt < FIFO_DEPTH) begin
                                            rfifo_mem[rfifo_wptr] <= shift_in;
                                            rfifo_wptr <= rfifo_wptr + 1'b1;
                                            rfifo_cnt  <= rfifo_cnt + 1'b1;
                                        end
                                        // block counter for SPIF
                                        if (spif == 1'b0) begin
                                            // count transfers toward SPIF
                                            if (spif_cnt == sper_reg[7:6]) begin
                                                spif <= 1'b1;
                                                spif_cnt <= 3'd0;
                                            end else begin
                                                spif_cnt <= spif_cnt + 1'b1;
                                            end
                                        end
                                    end else begin
                                        bit_cnt <= bit_cnt - 1'b1;
                                        // prepare MOSI for next bit (CPHA=0) before next leading edge
                                        mosi_o <= shift_out[bit_cnt-1];
                                    end
                                end else begin // CPHA = 1
                                    // trailing edge – sample MISO
                                    shift_in[bit_cnt] <= miso_i;
                                    if (bit_cnt == 0) begin
                                        // transfer finished
                                        nxt_state <= ST_IDLE;
                                        // push received byte
                                        if (rfifo_cnt < FIFO_DEPTH) begin
                                            rfifo_mem[rfifo_wptr] <= shift_in;
                                            rfifo_wptr <= rfifo_wptr + 1'b1;
                                            rfifo_cnt  <= rfifo_cnt + 1'b1;
                                        end
                                        // SPIF handling
                                        if (spif == 1'b0) begin
                                            if (spif_cnt == sper_reg[7:6]) begin
                                                spif <= 1'b1;
                                                spif_cnt <= 3'd0;
                                            end else begin
                                                spif_cnt <= spif_cnt + 1'b1;
                                            end
                                        end
                                    end else begin
                                        bit_cnt <= bit_cnt - 1'b1;
                                    end
                                end
                            end else begin
                                // leading edge (sck moving away from CPOL)
                                if (spcr_reg[2]) begin // CPHA = 1
                                    // set MOSI for current bit
                                    mosi_o <= shift_out[bit_cnt];
                                end else begin // CPHA = 0
                                    // MOSI already set before leading edge
                                    // nothing to do
                                end
                            end
                        end else begin
                            half_cnt <= half_cnt - 1'b1;
                        end
                    end
                endcase
                cur_state <= nxt_state;
            end

            // --------------------------------------------------------
            // Interrupt output
            // --------------------------------------------------------
            inta_o <= spif && spcr_reg[7]; // SPIE = bit7

            // --------------------------------------------------------
            // Output assignments
            // --------------------------------------------------------
            sck_o <= (spcr_reg[6]) ? sck_reg : 1'b0; // forced low when disabled
        end
    end

    // ------------------------------------------------------------
    // Block counter for SPIF (counts transfers within a block)
    // ------------------------------------------------------------
    logic [2:0] spif_cnt; // enough for ICNT up to 3
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif_cnt <= 3'd0;
        end else if (spcr_reg[6] == 1'b0) begin
            spif_cnt <= 3'd0; // reset when core disabled
        end else if (spif) begin
            spif_cnt <= 3'd0; // reset after flag set
        end else if (cur_state == ST_ACTIVE && half_cnt == 0 && sck_reg == spcr_reg[3]) begin
            // transfer completed detection already handled above; this block ensures counter increments only once per transfer
            // No additional logic needed here because we already incremented in the state machine.
        end
    end

endmodule
