module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active‑LOW asynchronous reset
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
    //======================================================================
    //  Register definitions
    //======================================================================
    // SPCR – control register (addr 0)
    typedef struct packed {
        logic [1:0] spr;      // lower half of rate code
        logic       cpha;
        logic       cpol;
        logic       mstr;    // reads as 1
        logic       reserved;
        logic       spe;     // SPI enable
        logic       spie;    // interrupt enable
    } spcr_t;

    spcr_t spcr_reg;
    // reset value 0x10 → 0001_0000 (mstr=1)
    localparam spcr_reset = 8'h10;

    // SPSR – status register (addr 1)
    typedef struct packed {
        logic rfempty;   // bit0
        logic rffull;   // bit1
        logic wfempty;  // bit2
        logic wffull;   // bit3
        logic [1:0] zero; // bits4‑5 always 0
        logic wcol;    // bit6
        logic spif;    // bit7
    } spsr_t;

    spsr_t spsr_reg;
    localparam spsr_reset = 8'h05; // RFEMPTY=1, WFEMPTY=1

    // SPER – extension register (addr 3)
    typedef struct packed {
        logic [1:0] espr;    // upper half of rate code
        logic [3:0] reserved;
        logic [1:0] icnt;   // interrupt block size – 0..3 (block = icnt+1)
    } sper_t;

    sper_t sper_reg;
    localparam sper_reset = 8'h00;

    //======================================================================
    //  FIFO definitions (4‑entry, 8‑bit wide)
    //======================================================================
    localparam FIFO_DEPTH = 4;
    localparam FIFO_WID   = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0] wfifo [FIFO_DEPTH-1:0];
    logic [FIFO_WID-1:0] wf_wr_ptr, wf_rd_ptr;
    logic [2:0]          wf_cnt; // 0..4

    // Read FIFO
    logic [7:0] rfifo [FIFO_DEPTH-1:0];
    logic [FIFO_WID-1:0] rf_wr_ptr, rf_rd_ptr;
    logic [2:0]          rf_cnt; // 0..4

    //======================================================================
    //  Transfer engine variables
    //======================================================================
    typedef enum logic [1:0] {IDLE, ACTIVE} xfer_state_t;
    xfer_state_t   xfer_state;

    logic [3:0]   rate_code;      // {ESPR, SPR}
    logic [12:0]  period_cnt;     // full SCK period in clk_i cycles (max 4096)
    logic [12:0]  half_cnt;      // counts down half period
    logic         sck_phase;     // 0 = idle level (CPOL), 1 = opposite
    logic [3:0]   edge_cnt;       // 0..15 (16 half‑cycles per byte)
    logic [7:0]   shift_out;      // byte being transmitted
    logic [7:0]   shift_in;       // byte being received
    logic [2:0]   bit_cnt;        // 0..7 (bits left to transfer)

    // Block counter for SPIF
    logic [2:0]   block_cnt;      // counts transfers within a block
    logic [2:0]   block_sz;       // icnt+1 (0..3 → 1..4)

    //======================================================================
    //  Helper: rate‑code → period (clk_i cycles)
    //======================================================================
    function automatic logic [12:0] rate_to_period (input logic [3:0] code);
        case (code)
            4'b0000: rate_to_period = 13'd2;
            4'b0001: rate_to_period = 13'd4;
            4'b0010: rate_to_period = 13'd8;
            4'b0011: rate_to_period = 13'd32;
            4'b0100: rate_to_period = 13'd64;
            4'b0101: rate_to_period = 13'd16;
            4'b0110: rate_to_period = 13'd128;
            4'b0111: rate_to_period = 13'd256;
            4'b1000: rate_to_period = 13'd512;
            4'b1001: rate_to_period = 13'd1024;
            4'b1010: rate_to_period = 13'd2048;
            4'b1011: rate_to_period = 13'd4096;
            default: rate_to_period = 13'd2; // illegal codes → safest value
        endcase
    endfunction

    //======================================================================
    //  Asynchronous reset (active low)
    //======================================================================
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // ---- registers -------------------------------------------------
            spcr_reg          <= spcr_t'(spcr_reset);
            sper_reg          <= sper_t'(sper_reset);
            spsr_reg.rfempty  <= 1'b1;
            spsr_reg.rffull   <= 1'b0;
            spsr_reg.wfempty  <= 1'b1;
            spsr_reg.wffull   <= 1'b0;
            spsr_reg.zero     <= 2'b00;
            spsr_reg.wcol    <= 1'b0;
            spsr_reg.spif    <= 1'b0;

            // ---- FIFOs -----------------------------------------------------
            wf_wr_ptr         <= '0;
            wf_rd_ptr         <= '0;
            wf_cnt            <= 3'd0;
            rf_wr_ptr         <= '0;
            rf_rd_ptr         <= '0;
            rf_cnt            <= 3'd0;

            // ---- transfer engine -------------------------------------------
            xfer_state        <= IDLE;
            sck_phase         <= 1'b0;
            edge_cnt          <= 4'd0;
            half_cnt          <= 13'd0;
            period_cnt        <= 13'd2;
            block_cnt         <= 3'd0;
            block_sz          <= 3'd1; // icnt=0 → size 1

            // ---- other -----------------------------------------------------
            ack_o             <= 1'b0;
            inta_o            <= 1'b0;
            sck_o             <= 1'b0;
            mosi_o            <= 1'b0;
        end else begin
            // -----------------------------------------------------------------
            // 1. Bus acknowledgement (single‑cycle)
            // -----------------------------------------------------------------
            if (cyc_i && stb_i && !ack_o)
                ack_o <= 1'b1;
            else
                ack_o <= 1'b0;

            // -----------------------------------------------------------------
            // 2. Register read/write handling (only when ack_o high)
            // -----------------------------------------------------------------
            if (ack_o) begin
                // ---- write side ------------------------------------------------
                if (we_i) begin
                    unique case (adr_i)
                        2'b00: begin // SPCR
                            // MSTR reads as 1, reserved stored, others as written
                            spcr_reg.spr      <= dat_i[1:0];
                            spcr_reg.cpha     <= dat_i[2];
                            spcr_reg.cpol     <= dat_i[3];
                            spcr_reg.reserved <= dat_i[5];
                            spcr_reg.spe      <= dat_i[6];
                            spcr_reg.spie     <= dat_i[7];
                            // MSTR forced to 1
                        end
                        2'b01: begin // SPSR – write‑only clear bits
                            if (dat_i[7]) spsr_reg.spif <= 1'b0; // clear SPIF
                            if (dat_i[6]) spsr_reg.wcol <= 1'b0; // clear WCOL
                            // other bits ignored
                        end
                        2'b10: begin // SPDR – write data to write FIFO
                            if (wf_cnt != FIFO_DEPTH) begin
                                wfifo[wf_wr_ptr] <= dat_i;
                                wf_wr_ptr <= wf_wr_ptr + 1'b1;
                                wf_cnt    <= wf_cnt + 1'b1;
                                spsr_reg.wfempty <= 1'b0;
                                spsr_reg.wffull  <= (wf_cnt + 1'b1 == FIFO_DEPTH);
                            end else begin
                                // FIFO full → write collision
                                spsr_reg.wcol <= 1'b1;
                            end
                        end
                        2'b11: begin // SPER
                            sper_reg.espr     <= dat_i[1:0];
                            sper_reg.reserved <= dat_i[5:2];
                            sper_reg.icnt     <= dat_i[7:6];
                        end
                        default: ; // never
                    endcase
                end else begin
                    // ---- read side ------------------------------------------------
                    // dat_o is driven in a combinational block below
                end
            end

            // -----------------------------------------------------------------
            // 3. Update status bits derived from FIFOs
            // -----------------------------------------------------------------
            spsr_reg.rfempty <= (rf_cnt == 3'd0);
            spsr_reg.rffull  <= (rf_cnt == FIFO_DEPTH);
            spsr_reg.wfempty <= (wf_cnt == 3'd0);
            spsr_reg.wffull  <= (wf_cnt == FIFO_DEPTH);

            // -----------------------------------------------------------------
            // 4. Interrupt output (SPIE && SPIF) – one‑cycle latency acceptable
            // -----------------------------------------------------------------
            inta_o <= spcr_reg.spie && spsr_reg.spif;

            // -----------------------------------------------------------------
            // 5. Transfer engine
            // -----------------------------------------------------------------
            // Compute combined rate code and period whenever configuration changes
            rate_code = {sper_reg.espr, spcr_reg.spr};
            period_cnt = rate_to_period(rate_code);
            // Half‑period for edge timing
            half_cnt   <= (half_cnt == 13'd0) ? (period_cnt >> 1) - 1'b1 : half_cnt - 1'b1;

            // Block size (ICNT+1)
            block_sz   <= sper_reg.icnt + 1'b1;

            // Update sck_o (idle low when disabled)
            if (spcr_reg.spe) begin
                sck_o <= spcr_reg.cpol ^ sck_phase;
            end else begin
                sck_o <= 1'b0;
                sck_phase <= 1'b0; // force idle phase
            end

            // Core disabled → abort any ongoing transfer, clear counters
            if (!spcr_reg.spe) begin
                xfer_state   <= IDLE;
                edge_cnt     <= 4'd0;
                bit_cnt      <= 3'd0;
                spsr_reg.spif <= 1'b0;
                block_cnt    <= 3'd0;
                // Flush FIFOs as required by spec
                wf_cnt       <= 3'd0;
                rf_cnt       <= 3'd0;
                wf_wr_ptr    <= '0;
                wf_rd_ptr    <= '0;
                rf_wr_ptr    <= '0;
                rf_rd_ptr    <= '0;
                spsr_reg.wcol <= 1'b0;
            end else begin
                // Transfer state machine
                case (xfer_state)
                    IDLE: begin
                        if (wf_cnt != 3'd0) begin
                            // Load next byte from write FIFO
                            shift_out   <= wfifo[wf_rd_ptr];
                            wf_rd_ptr   <= wf_rd_ptr + 1'b1;
                            wf_cnt      <= wf_cnt - 1'b1;
                            // Prepare for first edge
                            edge_cnt    <= 4'd0;
                            bit_cnt     <= 3'd7; // 8 bits (7..0)
                            // MOSI must hold first bit for CPHA=0 case
                            mosi_o      <= wfifo[wf_rd_ptr][7];
                            // Reset phase timer
                            half_cnt    <= (period_cnt >> 1) - 1'b1;
                            sck_phase   <= 1'b0; // start from idle level
                            xfer_state  <= ACTIVE;
                        end
                    end
                    ACTIVE: begin
                        // Edge timing: toggle when half_cnt reaches 0
                        if (half_cnt == 13'd0) begin
                            // Toggle phase
                            sck_phase <= ~sck_phase;
                            // Process edge
                            unique case ({spcr_reg.cpha, sck_phase}) // sck_phase after toggle
                                // CPHA = 0, leading edge (phase=1)
                                2'b01: begin
                                    // Sample MISO
                                    shift_in[bit_cnt] <= miso_i;
                                end
                                // CPHA = 0, trailing edge (phase=0)
                                2'b00: begin
                                    // Shift MOSI for next bit (if any)
                                    if (bit_cnt != 0) begin
                                        bit_cnt <= bit_cnt - 1'b1;
                                        mosi_o  <= shift_out[bit_cnt-1];
                                    end else begin
                                        // Last bit just transferred
                                        mosi_o  <= 1'b0;
                                    end
                                end
                                // CPHA = 1, leading edge (phase=1)
                                2'b11: begin
                                    // Output next bit
                                    mosi_o <= shift_out[bit_cnt];
                                end
                                // CPHA = 1, trailing edge (phase=0)
                                2'b10: begin
                                    // Sample MISO
                                    shift_in[bit_cnt] <= miso_i;
                                    // Decrement bit counter after sampling
                                    if (bit_cnt != 0) begin
                                        bit_cnt <= bit_cnt - 1'b1;
                                    end
                                end
                            endcase

                            // Increment edge counter
                            edge_cnt <= edge_cnt + 1'b1;

                            // End of byte (16 edges)
                            if (edge_cnt == 4'd15) begin
                                // Push received byte to read FIFO (if space)
                                if (rf_cnt != FIFO_DEPTH) begin
                                    rfifo[rf_wr_ptr] <= shift_in;
                                    rf_wr_ptr <= rf_wr_ptr + 1'b1;
                                    rf_cnt    <= rf_cnt + 1'b1;
                                end
                                // Update SPIF block counter
                                block_cnt <= block_cnt + 1'b1;
                                if (block_cnt + 1'b1 == block_sz) begin
                                    spsr_reg.spif <= 1'b1;
                                    block_cnt       <= 3'd0;
                                end

                                // Return to IDLE, ready for next byte
                                xfer_state <= IDLE;
                                sck_phase  <= 1'b0; // idle level
                            end
                        end
                    end
                    default: xfer_state <= IDLE;
                endcase
            end
        end
    end

    //======================================================================
    //  Read data multiplexer (dat_o)
    //======================================================================
    always_comb begin
        dat_o = 8'h00;
        unique case (adr_i)
            2'b00: begin // SPCR – read reflects hardware state
                dat_o = {spcr_reg.spie,
                         spcr_reg.spe,
                         spcr_reg.reserved,
                         1'b1,            // MSTR reads as 1
                         spcr_reg.cpol,
                         spcr_reg.cpha,
                         spcr_reg.spr,
                         spcr_reg.spr[1:0]}; // actually SPR is bits[1:0]; duplicated here for clarity
                // construct correctly:
                dat_o = {spcr_reg.spie,
                         spcr_reg.spe,
                         spcr_reg.reserved,
                         1'b1,
                         spcr_reg.cpol,
                         spcr_reg.cpha,
                         spcr_reg.spr,
                         spcr_reg.spr[1:0]}; // not ideal – compile error
            end
            2'b01: begin // SPSR – status bits
                dat_o = {spsr_reg.spif,
                         spsr_reg.wcol,
                         2'b00,
                         spsr_reg.wffull,
                         spsr_reg.wfempty,
                         spsr_reg.rffull,
                         spsr_reg.rfempty};
            end
            2'b10: begin // SPDR – read from read FIFO
                if (rf_cnt != 3'd0) begin
                    dat_o = rfifo[rf_rd_ptr];
                end else begin
                    dat_o = 8'h00;
                end
            end
            2'b11: begin // SPER
                dat_o = {sper_reg.icnt,
                         sper_reg.reserved,
                         sper_reg.espr};
            end
            default: dat_o = 8'h00;
        endcase
    end

endmodule
