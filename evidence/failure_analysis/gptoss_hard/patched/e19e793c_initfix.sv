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
    // Types
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE,
        S_TRANSFER
    } state_t;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    // Control registers
    logic [7:0] spcr_q;   // SPCR
    logic [7:0] sper_q;   // SPER
    logic       spif_q;  // SPIF flag  (bit7 of SPSR)
    logic       wcol_q;  // WCOL flag (bit6 of SPSR)

    // ------------------------------------------------------------
    // Register file write handling
    // ------------------------------------------------------------
    // SPCR bits
    logic       spi_e; assign spi_e = spcr_q[7]; // interrupt enable
    logic       spe; assign spe = spcr_q[6]; // SPI enable
    logic       cpol; assign cpol = spcr_q[3]; // CPOL
    logic       cpha; assign cpha = spcr_q[2]; // CPHA
    logic [1:0] spr; assign spr = spcr_q[1:0]; // rate low bits

    // SPER bits
    logic [1:0] icnt; assign icnt = sper_q[7:6]; // ICNT
    logic [1:0] espr; assign espr = sper_q[1:0]; // rate high bits

    // Rate code and period
    function automatic int period_from_code(input logic [3:0] code);
        case (code)
            4'b0000: period_from_code = 2;
            4'b0001: period_from_code = 4;
            4'b0010: period_from_code = 8;
            4'b0011: period_from_code = 32;
            4'b0100: period_from_code = 64;
            4'b0101: period_from_code = 16;
            4'b0110: period_from_code = 128;
            4'b0111: period_from_code = 256;
            4'b1000: period_from_code = 512;
            4'b1001: period_from_code = 1024;
            4'b1010: period_from_code = 2048;
            4'b1011: period_from_code = 4096;
            default: period_from_code = 2; // never used per spec
        endcase
    endfunction

    logic [3:0] rate_code;
    logic [12:0] full_period; // max 4096 fits in 13 bits
    logic [12:0] half_period;
    assign rate_code   = {espr, spr};
    assign full_period = period_from_code(rate_code);
    assign half_period = full_period >> 1;

    // ------------------------------------------------------------
    // Write & Read FIFOs (depth 4)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTRW = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0] wfifo_mem [FIFO_DEPTH-1:0];
    logic [FIFO_PTRW-1:0] wfifo_wptr, wfifo_rptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] wfifo_cnt; // 0..4

    // Read FIFO
    logic [7:0] rfifo_mem [FIFO_DEPTH-1:0];
    logic [FIFO_PTRW-1:0] rfifo_wptr, rfifo_rptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rfifo_cnt; // 0..4

    // FIFO status helpers
    logic wfifo_full; assign wfifo_full = (wfifo_cnt == FIFO_DEPTH);
    logic wfifo_empty; assign wfifo_empty = (wfifo_cnt == 0);
    logic rfifo_full; assign rfifo_full = (rfifo_cnt == FIFO_DEPTH);
    logic rfifo_empty; assign rfifo_empty = (rfifo_cnt == 0);

    // ------------------------------------------------------------
    // Bus interface
    // ------------------------------------------------------------
    // Acknowledge generation (single cycle pulse)
    logic access;
    assign access = cyc_i & stb_i;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
        end else begin
            // generate a one‑cycle pulse when a new access appears
            ack_o <= (access & ~ack_o);
        end
    end

    // Data output (combinational, stable while ack_o=1)
    logic [7:0] read_data_mux;
    always_comb begin
        case (adr_i)
            2'd0: read_data_mux = spcr_q;
            2'd1: read_data_mux = {spif_q, wcol_q, 2'b00,
                                   (wfifo_full ? 1'b1 : 1'b0), // WFFULL
                                   (wfifo_empty ? 1'b1 : 1'b0), // WFEMPTY
                                   (rfifo_full ? 1'b1 : 1'b0), // RFFULL
                                   (rfifo_empty ? 1'b1 : 1'b0)}; // RFEMPTY
            2'd2: read_data_mux = rfifo_mem[rfifo_rptr]; // oldest byte
            2'd3: read_data_mux = sper_q;
            default: read_data_mux = 8'h00;
        endcase
    end
    assign dat_o = read_data_mux;

    // Write handling (performed on same cycle as ack_o=1)
    logic pop_rfifo; // pop read FIFO on SPDR read
    logic push_wfifo; // push write FIFO on SPDR write
    logic [7:0] wdata;
    assign pop_rfifo = (ack_o && (adr_i == 2'd2) && !we_i && !rfifo_empty);
    assign push_wfifo = (ack_o && (adr_i == 2'd2) &&  we_i && !wfifo_full);
    assign wdata = dat_i;

    // ------------------------------------------------------------
    // Control register writes
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q <= 8'h10; // reset value, SPE=0 etc.
            sper_q <= 8'h00;
            spif_q <= 1'b0;
            wcol_q <= 1'b0;
            // FIFOs cleared
            wfifo_wptr <= '0; wfifo_rptr <= '0; wfifo_cnt <= '0;
            rfifo_wptr <= '0; rfifo_rptr <= '0; rfifo_cnt <= '0;
        end else begin
            // ------ SPCR write ------
            if (ack_o && we_i && (adr_i == 2'd0)) begin
                spcr_q <= dat_i;
            end

            // ------ SPER write ------
            if (ack_o && we_i && (adr_i == 2'd3)) begin
                sper_q <= dat_i;
            end

            // ------ SPSR write (only bits 7 and 6 are actionable) ------
            if (ack_o && we_i && (adr_i == 2'd1)) begin
                if (dat_i[7]) spif_q <= 1'b0; // clear SPIF
                if (dat_i[6]) wcol_q <= 1'b0; // clear WCOL
            end

            // ------ SPDR write (write FIFO) ------
            if (push_wfifo) begin
                wfifo_mem[wfifo_wptr] <= wdata;
                wfifo_wptr <= wfifo_wptr + 1'b1;
                wfifo_cnt  <= wfifo_cnt + 1'b1;
            end else if (ack_o && we_i && (adr_i == 2'd2) && wfifo_full) begin
                // write collision
                wcol_q <= 1'b1;
            end

            // ------ SPDR read (pop read FIFO) ------
            if (pop_rfifo) begin
                rfifo_rptr <= rfifo_rptr + 1'b1;
                rfifo_cnt  <= rfifo_cnt - 1'b1;
            end

            // ------ Core disable handling ------
            if (!spe) begin
                // abort any transfer, clear FIFOs, flags
                wfifo_wptr <= '0; wfifo_rptr <= '0; wfifo_cnt <= '0;
                rfifo_wptr <= '0; rfifo_rptr <= '0; rfifo_cnt <= '0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
                // abort transfer state
                tx_state <= S_IDLE;
                bit_cnt  <= 3'd0;
                sck_int  <= 1'b0;
                clk_div_cnt <= 13'd0;
            end
        end
    end

    // ------------------------------------------------------------
    // Transfer state machine
    // ------------------------------------------------------------
    state_t tx_state;
    logic [2:0] bit_cnt;          // 0..7
    logic [7:0] tx_shift;        // shift register for MOSI
    logic [7:0] rx_shift;        // shift register for MISO
    logic [12:0] clk_div_cnt;    // divider counter
    logic sck_int;               // internal SCK before output

    // Count of transfers for SPIF generation
    logic [$clog2(4)-1:0] block_cnt; // up to 4 transfers (ICNT max 3, but plus 1)

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            tx_state      <= S_IDLE;
            bit_cnt       <= 3'd0;
            tx_shift      <= 8'h00;
            rx_shift      <= 8'h00;
            clk_div_cnt   <= 13'd0;
            sck_int       <= 1'b0;
            block_cnt     <= 2'd0;
            spif_q        <= 1'b0;
        end else begin
            // Default idle SCK when disabled
            if (!spe) begin
                sck_int <= 1'b0;
            end else begin
                // ----------------------------------------------------
                // Clock divider for SCK generation
                // ----------------------------------------------------
                if (tx_state == S_TRANSFER) begin
                    if (clk_div_cnt == half_period-1) begin
                        sck_int     <= ~sck_int; // toggle
                        clk_div_cnt <= 13'd0;
                    end else begin
                        clk_div_cnt <= clk_div_cnt + 1'b1;
                    end
                end else begin
                    // idle level = CPOL
                    sck_int <= cpol;
                    clk_div_cnt <= 13'd0;
                end

                // ----------------------------------------------------
                // Transfer state machine
                // ----------------------------------------------------
                case (tx_state)
                    S_IDLE: begin
                        if (spe && !wfifo_empty) begin
                            // start a new byte transfer
                            tx_shift <= wfifo_mem[wfifo_rptr];
                            // pop write FIFO
                            wfifo_rptr <= wfifo_rptr + 1'b1;
                            wfifo_cnt  <= wfifo_cnt - 1'b1;
                            bit_cnt    <= 3'd7;
                            // set SCK to idle (CPOL) and wait two cycles for spec
                            sck_int    <= cpol;
                            clk_div_cnt <= 13'd0;
                            tx_state   <= S_TRANSFER;
                        end
                    end
                    S_TRANSFER: begin
                        // detect edges relative to CPOL
                        logic leading_edge;
                        leading_edge = (sck_int != cpol); // transition away from CPOL

                        // ----------------------------------------------------------------
                        // MOSI handling
                        // ----------------------------------------------------------------
                        if ( (cpha==1'b0 && !leading_edge) || // CPHA=0 shift on trailing
                             (cpha==1'b1 &&  leading_edge) ) begin
                            // shift out next bit (MSB first)
                            mosi_o <= tx_shift[7];
                            tx_shift <= {tx_shift[6:0], 1'b0};
                        end else begin
                            // hold previous MOSI value
                            mosi_o <= tx_shift[7];
                        end

                        // ----------------------------------------------------------------
                        // MISO sampling
                        // ----------------------------------------------------------------
                        if ( (cpha==1'b0 &&  leading_edge) || // CPHA=0 sample on leading
                             (cpha==1'b1 && !leading_edge) ) begin
                            // sample at this edge
                            rx_shift[bit_cnt] <= miso_i;
                        end

                        // ----------------------------------------------------------------
                        // Bit counter
                        // ----------------------------------------------------------------
                        if (clk_div_cnt == half_period-1) begin
                            if (bit_cnt == 0) begin
                                // byte transfer complete
                                // push received byte into read FIFO (if space)
                                if (!rfifo_full) begin
                                    rfifo_mem[rfifo_wptr] <= rx_shift;
                                    rfifo_wptr <= rfifo_wptr + 1'b1;
                                    rfifo_cnt <= rfifo_cnt + 1'b1;
                                end
                                // block count for SPIF
                                if (block_cnt == icnt) begin
                                    spif_q   <= 1'b1;
                                    block_cnt <= 2'd0;
                                end else begin
                                    block_cnt <= block_cnt + 1'b1;
                                end

                                // Decide next action
                                if (!wfifo_empty) begin
                                    // start next transfer immediately
                                    tx_shift <= wfifo_mem[wfifo_rptr];
                                    wfifo_rptr <= wfifo_rptr + 1'b1;
                                    wfifo_cnt  <= wfifo_cnt - 1'b1;
                                    bit_cnt    <= 3'd7;
                                    // keep sck_int at idle level for at least half period (already will)
                                    // stay in S_TRANSFER
                                end else begin
                                    // no more data, go idle
                                    tx_state <= S_IDLE;
                                end
                            end else begin
                                // more bits to send
                                bit_cnt <= bit_cnt - 1'b1;
                            end
                        end
                    end
                    default: tx_state <= S_IDLE;
                endcase
            end
        end
    end

    // Output assignments
    assign sck_o = sck_int;

    // Interrupt output (may be delayed one cycle)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else       inta_o <= (spif_q && spi_e);
    end

endmodule
