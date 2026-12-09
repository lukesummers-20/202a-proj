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
    // --------------------------------------------------------------
    // Register definitions
    // --------------------------------------------------------------
    // SPCR
    logic [7:0] spcr_reg;
    // SPER
    logic [7:0] sper_reg;
    // Status flags
    logic        spif;
    logic        wcol;
    // Transfer block counter
    logic [1:0]  block_cnt; // up to 3 (ICNT max 3)
    // Configuration derived
    logic        spe, cpol, cpha;
    logic [1:0]  spr, espr;
    logic [3:0]  rate_code;
    logic [7:0]  icnt;
    // --------------------------------------------------------------
    // FIFO definitions (4‑entry each)
    // --------------------------------------------------------------
    // Write FIFO (TX)
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt; // 0‑4
    // Read FIFO (RX)
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt; // 0‑4
    // --------------------------------------------------------------
    // SPI transfer registers
    // --------------------------------------------------------------
    logic        tx_active;
    logic [2:0]  bit_cnt;          // 0‑7
    logic [7:0]  tx_shift;
    logic [7:0]  rx_shift;
    // --------------------------------------------------------------
    // Clock divider
    // --------------------------------------------------------------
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

    logic [12:0] half_period;    // up to 2048
    logic [12:0] half_cnt;
    logic        sck_int;         // internal toggling version of sck_o
    logic        leading_edge, trailing_edge;

    // --------------------------------------------------------------
    // Bus handshake
    // --------------------------------------------------------------
    logic read_stb, write_stb;
    assign read_stb  = cyc_i && stb_i && !we_i;
    assign write_stb = cyc_i && stb_i &&  we_i;

    // --------------------------------------------------------------
    // Acknowledge generation (single cycle)
    // --------------------------------------------------------------
    assign ack_o = cyc_i && stb_i;

    // --------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE   = 2'b00,
        RUN    = 2'b01
    } spi_state_t;

    spi_state_t spi_state, spi_state_nxt;

    // --------------------------------------------------------------
    // Main sequential block
    // --------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous reset
            spcr_reg      <= 8'h10;   // SPE=0, SPIE=0, reserved=0, MSTR=1, CPOL=0, CPHA=0, SPR=0
            sper_reg      <= 8'h00;
            spif          <= 1'b0;
            wcol          <= 1'b0;
            block_cnt     <= 2'b00;
            // FIFO pointers / counters
            tx_wr_ptr     <= 2'b00;
            tx_rd_ptr     <= 2'b00;
            tx_cnt        <= 3'b000;
            rx_wr_ptr     <= 2'b00;
            rx_rd_ptr     <= 2'b00;
            rx_cnt        <= 3'b000;
            // Transfer engine
            tx_active     <= 1'b0;
            bit_cnt       <= 3'b000;
            tx_shift      <= 8'h00;
            rx_shift      <= 8'h00;
            // Clock divider
            half_cnt      <= 13'd0;
            sck_int       <= 1'b0;
            // Output defaults
            sck_o         <= 1'b0;
            mosi_o        <= 1'b0;
            inta_o        <= 1'b0;
            dat_o         <= 8'h00;
            spi_state     <= IDLE;
        end else begin
            // ------------------------------------------------------
            // Decode configuration bits
            // ------------------------------------------------------
            spe   = spcr_reg[6];
            cpol  = spcr_reg[3];
            cpha  = spcr_reg[2];
            spr   = spcr_reg[1:0];
            espr  = sper_reg[1:0];
            rate_code = {espr, spr};
            icnt  = sper_reg[7:6];
            // Compute half_period from rate_code
            half_period = get_full_period(rate_code) >> 1; // divide by 2

            // ------------------------------------------------------
            // Bus write operations
            // ------------------------------------------------------
            if (write_stb) begin
                unique case (adr_i)
                    2'd0: begin
                        // SPCR, force MSTR (bit4) to 1
                        spcr_reg <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    end
                    2'd1: begin
                        // SPSR – clear flags on write‑1
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin
                        // SPDR – write FIFO
                        if (tx_cnt == 3'd4) begin
                            wcol <= 1'b1; // overflow
                        end else begin
                            tx_fifo_mem[tx_wr_ptr] <= dat_i;
                            tx_wr_ptr <= tx_wr_ptr + 2'b01;
                            tx_cnt    <= tx_cnt + 3'b001;
                        end
                    end
                    2'd3: begin
                        // SPER
                        sper_reg <= dat_i;
                    end
                    default: ;
                endcase
            end

            // ------------------------------------------------------
            // Bus read operations – capture read data
            // ------------------------------------------------------
            if (read_stb) begin
                unique case (adr_i)
                    2'd0: begin
                        // SPCR – MSTR always reads as 1
                        dat_o <= {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                    end
                    2'd1: begin
                        // SPSR – status flags
                        dat_o <= {
                            spif,
                            wcol,
                            1'b0,      // bit5 read as 0
                            1'b0,      // bit4 read as 0
                            (tx_cnt == 3'd4), // WFFULL
                            (tx_cnt == 3'd0), // WFEMPTY
                            (rx_cnt == 3'd4), // RFFULL
                            (rx_cnt == 3'd0)  // RFEMPTY
                        };
                    end
                    2'd2: begin
                        // SPDR – read FIFO
                        if (rx_cnt != 3'd0) begin
                            dat_o <= rx_fifo_mem[rx_rd_ptr];
                            rx_rd_ptr <= rx_rd_ptr + 2'b01;
                            rx_cnt    <= rx_cnt - 3'b001;
                        end else begin
                            dat_o <= 8'h00;
                        end
                    end
                    2'd3: begin
                        // SPER
                        dat_o <= sper_reg;
                    end
                    default: dat_o <= 8'h00;
                endcase
            end

            // ------------------------------------------------------
            // Transfer start logic
            // ------------------------------------------------------
            if (spe && !tx_active && (tx_cnt != 3'd0)) begin
                // Pull a byte from TX FIFO and start transfer
                tx_active           <= 1'b1;
                tx_shift            <= tx_fifo_mem[tx_rd_ptr];
                tx_rd_ptr           <= tx_rd_ptr + 2'b01;
                tx_cnt              <= tx_cnt - 3'b001;
                bit_cnt             <= 3'b000;
                // Load MOSI for CPHA=0 before first leading edge
                if (!cpha) mosi_o   <= tx_fifo_mem[tx_rd_ptr][7];
                // Reset clock divider
                half_cnt            <= 13'd0;
                sck_int             <= cpol; // idle level
                sck_o               <= cpol;
            end

            // ------------------------------------------------------
            // Clock divider and edge detection
            // ------------------------------------------------------
            leading_edge   <= 1'b0;
            trailing_edge  <= 1'b0;

            if (tx_active) begin
                if (half_cnt == half_period - 1) begin
                    // Toggle SCK
                    sck_int      <= ~sck_int;
                    half_cnt     <= 13'd0;
                    // Determine type of edge
                    leading_edge  <= (sck_int == ~cpol); // after toggle we are opposite CPOL
                    trailing_edge <= (sck_int ==  cpol);
                end else begin
                    half_cnt <= half_cnt + 13'd1;
                end
                sck_o <= sck_int;
            end else begin
                // When idle, SCK rests at CPOL
                sck_int <= cpol;
                sck_o   <= cpol;
                half_cnt <= 13'd0;
            end

            // ------------------------------------------------------
            // SPI data shift / capture handling
            // ------------------------------------------------------
            if (tx_active) begin
                // Capture on appropriate edge
                if (leading_edge) begin
                    if (!cpha) begin
                        // CPHA = 0 : sample MISO
                        rx_shift <= {rx_shift[6:0], miso_i};
                    end else begin
                        // CPHA = 1 : output MOSI
                        mosi_o   <= tx_shift[7];
                        tx_shift <= {tx_shift[6:0], 1'b0};
                    end
                end
                if (trailing_edge) begin
                    if (!cpha) begin
                        // CPHA = 0 : output MOSI
                        mosi_o   <= tx_shift[7];
                        tx_shift <= {tx_shift[6:0], 1'b0};
                    end else begin
                        // CPHA = 1 : sample MISO
                        rx_shift <= {rx_shift[6:0], miso_i};
                    end
                    // Bit count management
                    if (bit_cnt == 3'd7) begin
                        // Byte transfer complete
                        tx_active <= 1'b0;
                        // Push received byte to RX FIFO (host guarantees space)
                        rx_fifo_mem[rx_wr_ptr] <= rx_shift;
                        rx_wr_ptr <= rx_wr_ptr + 2'b01;
                        rx_cnt    <= rx_cnt + 3'b001;
                        // Update block counter for SPIF
                        if (block_cnt == icnt) begin
                            spif      <= 1'b1;
                            block_cnt <= 2'b00;
                        end else begin
                            block_cnt <= block_cnt + 2'b01;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 3'b001;
                    end
                end
            end

            // ------------------------------------------------------
            // SPE disable handling – abort ongoing transfer
            // ------------------------------------------------------
            if (!spe) begin
                tx_active  <= 1'b0;
                sck_o      <= 1'b0;
                mosi_o     <= 1'b0;
                // Reset FIFOs and flags
                tx_rd_ptr  <= 2'b00;
                tx_wr_ptr  <= 2'b00;
                tx_cnt     <= 3'b000;
                rx_rd_ptr  <= 2'b00;
                rx_wr_ptr  <= 2'b00;
                rx_cnt     <= 3'b000;
                spif       <= 1'b0;
                wcol       <= 1'b0;
                block_cnt  <= 2'b00;
            end

            // ------------------------------------------------------
            // Interrupt generation (one‑cycle delay allowed)
            // ------------------------------------------------------
            inta_o <= spif && spcr_reg[7]; // SPIE is bit7 of SPCR

        end
    end

endmodule
