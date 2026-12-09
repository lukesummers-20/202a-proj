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
    // SPCR (control)
    logic [7:0] spcr_q;
    // SPER (extension)
    logic [7:0] sper_q;
    // SPSR flags (SPIF, WCOL)
    logic       spif_q;
    logic       wcol_q;

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry deep)
    // ------------------------------------------------------------
    localparam FIFO_DEPTH = 4;
    localparam FIFO_PTR_W  = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0] w_fifo   [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] w_wr_ptr, w_rd_ptr;
    logic [FIFO_PTR_W-1:0] w_cnt; // 0..4

    // Read FIFO
    logic [7:0] r_fifo   [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] r_wr_ptr, r_rd_ptr;
    logic [FIFO_PTR_W-1:0] r_cnt; // 0..4

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE   = 2'b00,
        TX_ACTIVE = 2'b01
    } tx_state_t;

    tx_state_t  tx_state_q, tx_state_n;

    // shift registers
    logic [7:0] tx_shift_q, rx_shift_q;
    logic [2:0] bit_cnt_q;          // 0..7
    logic [12:0] half_cnt_q;        // counts clk cycles up to half_period
    logic        sck_reg_q;         // current SCK level
    logic        sck_toggle;       // pulse when toggle needed

    // ------------------------------------------------------------
    // Rate code handling
    // ------------------------------------------------------------
    // Rate code = {ESPR[1:0], SPR[1:0]}
    logic [3:0] rate_code;
    logic [12:0] period_cycles; // full period in clk cycles
    logic [12:0] half_period;  // half period

    // compute rate_code
    assign rate_code = {sper_q[7:6], spcr_q[1:0]};

    // period lookup (codes 0‑11, others not used)
    always_comb begin
        unique case (rate_code)
            4'd0 : period_cycles = 13'd2;
            4'd1 : period_cycles = 13'd4;
            4'd2 : period_cycles = 13'd8;
            4'd3 : period_cycles = 13'd32;
            4'd4 : period_cycles = 13'd64;
            4'd5 : period_cycles = 13'd16;
            4'd6 : period_cycles = 13'd128;
            4'd7 : period_cycles = 13'd256;
            4'd8 : period_cycles = 13'd512;
            4'd9 : period_cycles = 13'd1024;
            4'd10: period_cycles = 13'd2048;
            4'd11: period_cycles = 13'd4096;
            default: period_cycles = 13'd2; // never used
        endcase
    end
    assign half_period = period_cycles >> 1;

    // ------------------------------------------------------------
    // Bus acknowledge generation (single‑cycle pulse)
    // ------------------------------------------------------------
    logic ack_q;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_q <= 1'b0;
        end else begin
            // generate a single‑cycle ack when a new access appears
            ack_q <= (cyc_i && stb_i && !ack_q);
        end
    end
    assign ack_o = ack_q;

    // ------------------------------------------------------------
    // Bus read data
    // ------------------------------------------------------------
    logic [7:0] bus_rdata;
    always_comb begin
        case (adr_i)
            2'd0: bus_rdata = {spcr_q[7:5], 1'b1, spcr_q[3:0]}; // MSTR forced to 1
            2'd1: bus_rdata = {spif_q, wcol_q, 2'b00,
                               (w_cnt == FIFO_DEPTH), // WFFULL
                               (w_cnt == 0),           // WFEMPTY
                               (r_cnt == FIFO_DEPTH), // RFFULL
                               (r_cnt == 0)};          // RFEMPTY
            2'd2: bus_rdata = r_cnt ? r_fifo[r_rd_ptr] : 8'h00;
            2'd3: bus_rdata = sper_q;
            default: bus_rdata = 8'h00;
        endcase
    end
    assign dat_o = ack_o ? bus_rdata : 8'hzz; // drive only during ack

    // ------------------------------------------------------------
    // Bus write handling (performed on ack)
    // ------------------------------------------------------------
    // Helper signals
    logic we_spcr, we_spsr, we_spdr, we_sper;
    assign we_spcr = (adr_i == 2'd0) && we_i;
    assign we_spsr = (adr_i == 2'd1) && we_i;
    assign we_spdr = (adr_i == 2'd2) && we_i;
    assign we_sper = (adr_i == 2'd3) && we_i;

    // ------------------------------------------------------------
    // Main sequential block
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous reset (active low)
            spcr_q      <= 8'h10;          // reset value
            sper_q      <= 8'h00;
            spif_q      <= 1'b0;
            wcol_q      <= 1'b0;
            // FIFOs cleared
            w_wr_ptr    <= '0;
            w_rd_ptr    <= '0;
            w_cnt       <= '0;
            r_wr_ptr    <= '0;
            r_rd_ptr    <= '0;
            r_cnt       <= '0;
            // Transfer engine cleared
            tx_state_q  <= TX_IDLE;
            sck_reg_q   <= 1'b0;
            half_cnt_q  <= '0;
            bit_cnt_q   <= '0;
            tx_shift_q  <= 8'h00;
            rx_shift_q  <= 8'h00;
            // Outputs
            sck_o       <= 1'b0;
            mosi_o       <= 1'b0;
            inta_o       <= 1'b0;
        end else begin
            // --------------------------------------------------------
            // Write registers
            // --------------------------------------------------------
            if (ack_q) begin
                if (we_spcr) begin
                    // Preserve MSTR bit as 1, store other bits
                    spcr_q[7:5] <= dat_i[7:5];
                    spcr_q[4]   <= 1'b1; // MSTR forced
                    spcr_q[3:0] <= dat_i[3:0];
                end
                if (we_spsr) begin
                    if (dat_i[7]) spif_q <= 1'b0;
                    if (dat_i[6]) wcol_q <= 1'b0;
                end
                if (we_sper) begin
                    sper_q <= dat_i;
                end
                if (we_spdr) begin
                    // Write to write FIFO if enabled and not full
                    if (spcr_q[6]) begin // SPE enabled
                        if (w_cnt == FIFO_DEPTH) begin
                            wcol_q <= 1'b1; // set collision
                            // content undefined – we simply ignore write
                        end else begin
                            w_fifo[w_wr_ptr] <= dat_i;
                            w_wr_ptr <= w_wr_ptr + 1'b1;
                            w_cnt    <= w_cnt + 1'b1;
                        end
                    end
                end
                // Read from SPDR (pop read FIFO) – handled below
            end

            // --------------------------------------------------------
            // Read from SPDR (pop read FIFO)
            // --------------------------------------------------------
            if (ack_q && !we_i && (adr_i == 2'd2)) begin
                if (r_cnt != 0) begin
                    r_rd_ptr <= r_rd_ptr + 1'b1;
                    r_cnt    <= r_cnt - 1'b1;
                end
            end

            // --------------------------------------------------------
            // Core enable/disable handling
            // --------------------------------------------------------
            if (!spcr_q[6]) begin // SPE = 0 -> disabled
                // clear FIFOs and flags
                w_wr_ptr <= '0;
                w_rd_ptr <= '0;
                w_cnt    <= '0;
                r_wr_ptr <= '0;
                r_rd_ptr <= '0;
                r_cnt    <= '0;
                spif_q   <= 1'b0;
                wcol_q   <= 1'b0;
                // abort any transfer
                tx_state_q <= TX_IDLE;
                sck_reg_q  <= 1'b0; // idle level low; will be forced to CPOL later
                half_cnt_q <= '0;
                bit_cnt_q  <= '0;
                mosi_o     <= 1'b0;
            end else begin
                // ----------------------------------------------------
                // Transfer state machine
                // ----------------------------------------------------
                case (tx_state_q)
                    TX_IDLE: begin
                        // if FIFO not empty, start a new transfer
                        if (w_cnt != 0) begin
                            // pop write FIFO
                            tx_shift_q <= w_fifo[w_rd_ptr];
                            w_rd_ptr  <= w_rd_ptr + 1'b1;
                            w_cnt     <= w_cnt - 1'b1;
                            // prepare first MOSI (CPHA dependent)
                            if (spcr_q[2] == 1'b0) // CPHA = 0
                                mosi_o <= w_fifo[w_rd_ptr][7];
                            // reset counters
                            bit_cnt_q  <= 3'd0;
                            half_cnt_q <= '0;
                            sck_reg_q  <= spcr_q[3]; // CPOL level
                            tx_state_q <= TX_ACTIVE;
                        end else begin
                            // maintain idle SCK at CPOL level
                            sck_reg_q <= spcr_q[3];
                        end
                    end
                    TX_ACTIVE: begin
                        // count half‑period cycles
                        if (half_cnt_q == half_period-1) begin
                            // toggle SCK
                            sck_reg_q <= ~sck_reg_q;
                            half_cnt_q <= '0;
                            // detect edge type
                            if (sck_reg_q == spcr_q[3]) begin
                                // we just toggled to CPOL -> trailing edge
                                // Sample MISO for CPHA = 1
                                if (spcr_q[2] == 1'b1) begin
                                    rx_shift_q[7-bit_cnt_q] <= miso_i;
                                end
                                // Advance bit counter after trailing edge
                                if (bit_cnt_q == 3'd7) begin
                                    // Transfer complete
                                    // push received byte into read FIFO
                                    if (r_cnt != FIFO_DEPTH) begin
                                        r_fifo[r_wr_ptr] <= rx_shift_q;
                                        r_wr_ptr <= r_wr_ptr + 1'b1;
                                        r_cnt    <= r_cnt + 1'b1;
                                    end
                                    // set SPIF if block finished
                                    // count transfers towards SPIF
                                    // (simple implementation: increment a counter)
                                    // We'll use a simple counter
                                    // (see below)
                                    // Prepare next transfer or go idle
                                    if (w_cnt != 0) begin
                                        // start next byte immediately
                                        tx_shift_q <= w_fifo[w_rd_ptr];
                                        w_rd_ptr  <= w_rd_ptr + 1'b1;
                                        w_cnt     <= w_cnt - 1'b1;
                                        bit_cnt_q <= 3'd0;
                                        // set MOSI for next bit (CPHA dependent)
                                        if (spcr_q[2] == 1'b0) // CPHA=0
                                            mosi_o <= w_fifo[w_rd_ptr][7];
                                    end else begin
                                        tx_state_q <= TX_IDLE;
                                    end
                                end else begin
                                    // not last bit: prepare next MOSI (CPHA=0)
                                    if (spcr_q[2] == 1'b0) begin
                                        mosi_o <= tx_shift_q[7-(bit_cnt_q+1)];
                                    end
                                    bit_cnt_q <= bit_cnt_q + 1'b1;
                                end
                            end else begin
                                // we just toggled away from CPOL -> leading edge
                                // Sample MISO for CPHA = 0
                                if (spcr_q[2] == 1'b0) begin
                                    rx_shift_q[7-bit_cnt_q] <= miso_i;
                                end
                                // Output MOSI for CPHA = 1
                                if (spcr_q[2] == 1'b1) begin
                                    mosi_o <= tx_shift_q[7-bit_cnt_q];
                                end
                            end
                        end else begin
                            half_cnt_q <= half_cnt_q + 1'b1;
                        end
                        // keep SCK level
                        sck_reg_q <= sck_reg_q;
                    end
                    default: tx_state_q <= TX_IDLE;
                endcase
            end

            // --------------------------------------------------------
            // Update SCK output
            // --------------------------------------------------------
            sck_o <= sck_reg_q;

            // --------------------------------------------------------
            // Transfer count for SPIF
            // --------------------------------------------------------
            // Simple counter: increments each completed transfer while SPE=1
            // Reset when SPE cleared.
            static logic [7:0] trans_cnt;
            if (!spcr_q[6]) begin
                trans_cnt <= 8'd0;
            end else if (tx_state_q == TX_ACTIVE &&
                       half_cnt_q == half_period-1 &&
                       sck_reg_q == spcr_q[3] && // trailing edge
                       bit_cnt_q == 3'd7) begin
                // transfer just finished
                if (trans_cnt == sper_q[7:6]) begin
                    spif_q   <= 1'b1;
                    trans_cnt <= 8'd0;
                end else begin
                    trans_cnt <= trans_cnt + 1'b1;
                end
            end

            // --------------------------------------------------------
            // Interrupt output
            // --------------------------------------------------------
            inta_o <= spif_q && spcr_q[7];

        end
    end

endmodule
