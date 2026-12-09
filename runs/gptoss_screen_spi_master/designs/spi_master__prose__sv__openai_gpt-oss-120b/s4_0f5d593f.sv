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
    logic [7:0] spcr;   // Control register (reset 0x10)
    logic [7:0] sper;   // Extension register (reset 0x00)

    // Status flags
    logic       spif;   // SPI interrupt flag
    logic       wcol;   // Write collision flag

    // ------------------------------------------------------------
    // FIFO definitions (depth 4)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    typedef logic [7:0] fifo_t [0:FIFO_DEPTH-1];

    fifo_t      tx_fifo;          // write FIFO (bytes to transmit)
    fifo_t      rx_fifo;          // read FIFO (received bytes)

    logic [$clog2(FIFO_DEPTH):0] tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH):0] rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // ------------------------------------------------------------
    // SPI transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE  = 2'b00,
        ST_ACTIVE= 2'b01
    } spi_state_t;

    spi_state_t  spi_state, spi_state_nxt;
    logic [3:0]  edge_cnt;          // 0..15 (half‑period edges of a byte)
    logic [11:0] div_cnt;          // clock divider counter
    logic [11:0] half_period;       // half period in clk cycles
    logic        sck_int;          // internal SCK (toggles)
    logic [7:0]  tx_shift;
    logic [7:0]  rx_shift;
    logic [3:0]  block_cnt;        // counts completed transfers within a block
    logic [1:0]  icnt;             // ICNT = sper[7:6]

    // ------------------------------------------------------------
    // Helper: half‑period lookup
    // ------------------------------------------------------------
    function automatic logic [11:0] half_period_from_code (input logic [3:0] code);
        case (code)
            4'd0:  half_period_from_code = 12'd1;   // period 2 -> half 1
            4'd1:  half_period_from_code = 12'd2;   // period 4 -> half 2
            4'd2:  half_period_from_code = 12'd4;   // period 8 -> half 4
            4'd3:  half_period_from_code = 12'd16;  // period 32 -> half 16
            4'd4:  half_period_from_code = 12'd32;  // period 64 -> half 32
            4'd5:  half_period_from_code = 12'd8;   // period 16 -> half 8
            4'd6:  half_period_from_code = 12'd64;  // period 128 -> half 64
            4'd7:  half_period_from_code = 12'd128; // period 256 -> half 128
            4'd8:  half_period_from_code = 12'd256; // period 512 -> half 256
            4'd9:  half_period_from_code = 12'd512; // period 1024 -> half 512
            4'd10: half_period_from_code = 12'd1024;// period 2048 -> half 1024
            4'd11: half_period_from_code = 12'd2048;// period 4096 -> half 2048
            default: half_period_from_code = 12'd1; // not used codes
        endcase
    endfunction

    // ------------------------------------------------------------
    // Asynchronous reset (active low)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Register defaults
            spcr      <= 8'h10;
            sper      <= 8'h00;
            spif      <= 1'b0;
            wcol      <= 1'b0;
            // FIFO pointers / counters
            tx_wr_ptr <= '0;
            tx_rd_ptr <= '0;
            rx_wr_ptr <= '0;
            rx_rd_ptr <= '0;
            tx_cnt    <= '0;
            rx_cnt    <= '0;
            // Transfer engine
            spi_state <= ST_IDLE;
            sck_int   <= 1'b0;
            edge_cnt  <= '0;
            div_cnt   <= '0;
            half_period <= 12'd1;
            tx_shift  <= '0;
            rx_shift  <= '0;
            block_cnt <= '0;
            // Outputs
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            inta_o   <= 1'b0;
            sck_o    <= 1'b0;
            mosi_o   <= 1'b0;
        end else begin
            // ----------- Bus handling (single-cycle ACK) ------------
            ack_o <= cyc_i && stb_i;
            // Default read data
            dat_o <= 8'h00;

            // Process write accesses
            if (cyc_i && stb_i && we_i) begin
                unique case (adr_i)
                    2'd0: spcr <= dat_i;               // SPCR
                    2'd3: sper <= dat_i;               // SPER
                    2'd1: begin                         // SPSR - clear flags
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin                         // SPDR - write to TX FIFO
                        if (spcr[6]) begin // SPE must be enabled for FIFO to accept
                            if (tx_cnt != FIFO_DEPTH) begin
                                tx_fifo[tx_wr_ptr] <= dat_i;
                                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                                tx_cnt    <= tx_cnt + 1'b1;
                            end else begin
                                wcol <= 1'b1; // write collision
                            end
                        end
                    end
                endcase
            end

            // Process read accesses
            if (cyc_i && stb_i && !we_i) begin
                unique case (adr_i)
                    2'd0: begin // SPCR (MSTR forced to 1)
                        dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                    end
                    2'd1: begin // SPSR
                        dat_o <= {spif, wcol, 2'b00,
                                  (tx_cnt == FIFO_DEPTH),   // WFFULL
                                  (tx_cnt == 0),            // WFEMPTY
                                  (rx_cnt == FIFO_DEPTH),   // RFFULL
                                  (rx_cnt == 0)};           // RFEMPTY
                    end
                    2'd2: begin // SPDR read from RX FIFO
                        if (rx_cnt != 0) begin
                            dat_o <= rx_fifo[rx_rd_ptr];
                            rx_rd_ptr <= rx_rd_ptr + 1'b1;
                            rx_cnt    <= rx_cnt - 1'b1;
                        end
                    end
                    2'd3: dat_o <= sper;               // SPER
                endcase
            end

            // ----------- Update status flags -----------------------
            // FIFO status bits derived combinationally later

            // ----------- Handle SPE disable (core reset) ----------
            if (!spcr[6]) begin // SPE == 0
                // Abort any transfer
                spi_state   <= ST_IDLE;
                sck_int     <= spcr[3]; // CPOL
                edge_cnt    <= '0;
                div_cnt     <= '0;
                // Flush FIFOs
                tx_cnt      <= '0;
                rx_cnt      <= '0;
                tx_wr_ptr   <= '0;
                tx_rd_ptr   <= '0;
                rx_wr_ptr   <= '0;
                rx_rd_ptr   <= '0;
                // Clear flags
                spif        <= 1'b0;
                wcol        <= 1'b0;
                block_cnt   <= '0;
            end else begin
                // ----------- Compute half period from rate code -------
                logic [3:0] rate_code;
                rate_code = {sper[1:0], spcr[1:0]}; // ESPR:SPRx
                half_period = half_period_from_code(rate_code);

                // ----------- Transfer state machine --------------------
                spi_state_nxt = spi_state;
                case (spi_state)
                    ST_IDLE: begin
                        if (tx_cnt != 0) begin
                            // Load next byte from TX FIFO
                            tx_shift   <= tx_fifo[tx_rd_ptr];
                            tx_rd_ptr  <= tx_rd_ptr + 1'b1;
                            tx_cnt     <= tx_cnt - 1'b1;
                            // Prepare MOSI for first bit (CPHA =0 case)
                            mosi_o     <= tx_fifo[tx_rd_ptr][7];
                            // Reset edge counter and divider
                            edge_cnt   <= 4'd0;
                            div_cnt    <= 12'd0;
                            sck_int    <= spcr[3]; // start at CPOL level
                            spi_state_nxt = ST_ACTIVE;
                        end
                    end
                    ST_ACTIVE: begin
                        // Clock divider
                        if (div_cnt == half_period - 1) begin
                            // Toggle SCK
                            sck_int <= ~sck_int;
                            div_cnt <= 12'd0;
                            // Determine edge type
                            logic leading_edge;
                            leading_edge = (sck_int == ~spcr[3]); // moved away from CPOL

                            // ---- Leading edge actions ----
                            if (leading_edge) begin
                                if (spcr[2] == 1'b0) begin
                                    // CPHA = 0 : sample MISO
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                end else begin
                                    // CPHA = 1 : shift out next bit
                                    mosi_o   <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                    edge_cnt <= edge_cnt + 1'b1;
                                end
                            end else begin
                                // ---- Trailing edge actions ----
                                if (spcr[2] == 1'b0) begin
                                    // CPHA = 0 : shift out next bit
                                    mosi_o   <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                    edge_cnt <= edge_cnt + 1'b1;
                                end else begin
                                    // CPHA = 1 : sample MISO
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                    edge_cnt <= edge_cnt + 1'b1;
                                end
                            end

                            // When 16 edges have occurred, a byte is done
                            if (edge_cnt == 4'd15) begin
                                // Push received byte to RX FIFO
                                if (rx_cnt != FIFO_DEPTH) begin
                                    rx_fifo[rx_wr_ptr] <= rx_shift;
                                    rx_wr_ptr <= rx_wr_ptr + 1'b1;
                                    rx_cnt    <= rx_cnt + 1'b1;
                                end
                                // Update block counter for SPIF
                                icnt = sper[7:6];
                                if (block_cnt == icnt) begin
                                    spif <= 1'b1;
                                    block_cnt <= '0;
                                end else begin
                                    block_cnt <= block_cnt + 1'b1;
                                end
                                // Prepare for next byte or idle
                                if (tx_cnt != 0) begin
                                    // Load next byte immediately
                                    tx_shift   <= tx_fifo[tx_rd_ptr];
                                    tx_rd_ptr  <= tx_rd_ptr + 1'b1;
                                    tx_cnt    <= tx_cnt - 1'b1;
                                    // First MOSI for CPHA=0 case
                                    if (spcr[2] == 1'b0) begin
                                        mosi_o <= tx_fifo[tx_rd_ptr][7];
                                    end
                                    edge_cnt  <= 4'd0;
                                    // Keep SCK at CPOL level between bytes
                                    sck_int   <= spcr[3];
                                end else begin
                                    // No more data – go idle
                                    spi_state_nxt = ST_IDLE;
                                    sck_int   <= spcr[3];
                                end
                            end
                        end else begin
                            div_cnt <= div_cnt + 1'b1;
                        end
                    end
                endcase
                spi_state <= spi_state_nxt;
            end

            // ----------------------------------------------------
            // Drive output pins
            // ----------------------------------------------------
            sck_o  <= sck_int;
            // mosi_o already driven within state machine

            // ----------------------------------------------------
            // Interrupt output (allow 1‑cycle latency)
            // ----------------------------------------------------
            inta_o <= spif && spcr[7];
        end
    end

endmodule
