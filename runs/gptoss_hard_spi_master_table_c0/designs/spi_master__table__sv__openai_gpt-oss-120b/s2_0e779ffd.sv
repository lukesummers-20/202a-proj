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
    // Types and parameters
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE    = 2'b00,
        LOAD    = 2'b01,
        TRANSFER= 2'b10,
        DONE    = 2'b11
    } spi_state_t;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    logic [7:0] spcr;   // Control register
    logic [7:0] sper;  // Extension register
    logic [7:0] spsr;  // Status register (bits 5:4 always 0)

    // ------------------------------------------------------------
    // FIFO – write (TX) and read (RX)
    // ------------------------------------------------------------
    localparam FIFO_DEPTH = 4;
    localparam FIFO_PTR_W = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0] wfifo [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] w_wr_ptr, w_rd_ptr;
    logic [FIFO_PTR_W:0]   w_cnt; // 0..4

    // Read FIFO
    logic [7:0] rfifo [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] r_wr_ptr, r_rd_ptr;
    logic [FIFO_PTR_W:0]   r_cnt; // 0..4

    // ------------------------------------------------------------
    // SPI engine signals
    // ------------------------------------------------------------
    spi_state_t    spi_state, spi_next_state;
    logic [7:0]    tx_shift;
    logic [7:0]    rx_shift;
    logic [2:0]    bit_cnt;          // 0..7
    logic [15:0]   period;           // full SCK period in clk cycles
    logic [15:0]   half_period;      // half period
    logic [15:0]   sck_cnt;          // counts clk cycles inside half period
    logic          sck_toggle;       // toggles each half period
    logic          sck_edge;         // asserted when sck toggles this cycle
    logic          cpol;             // CPOL from SPCR[3]
    logic          cpha;             // CPHA from SPCR[2]
    logic [1:0]    spr;              // SPR from SPCR[1:0]
    logic [1:0]    espr;             // ESPR from SPER[1:0]
    logic [1:0]    icnt;             // ICNT from SPER[7:6]
    logic [1:0]    blk_cnt;          // counts transfers within block (max 4)

    // ------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------
    function automatic logic [15:0] period_from_code(input logic [3:0] code);
        // Table from the specification
        case (code)
            4'b0000: period_from_code = 16'd2;
            4'b0001: period_from_code = 16'd4;
            4'b0010: period_from_code = 16'd8;
            4'b0011: period_from_code = 16'd32;
            4'b0100: period_from_code = 16'd64;
            4'b0101: period_from_code = 16'd16;
            4'b0110: period_from_code = 16'd128;
            4'b0111: period_from_code = 16'd256;
            4'b1000: period_from_code = 16'd512;
            4'b1001: period_from_code = 16'd1024;
            4'b1010: period_from_code = 16'd2048;
            4'b1011: period_from_code = 16'd4096;
            default: period_from_code = 16'd2; // never used per spec
        endcase
    endfunction

    // ------------------------------------------------------------
    // Reset and default values
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous active‑low reset
            spcr       <= 8'h10;   // MSTR=1, rest 0
            sper       <= 8'h00;
            spsr       <= 8'h00;
            // FIFOs cleared
            w_wr_ptr   <= '0; w_rd_ptr <= '0; w_cnt <= '0;
            r_wr_ptr   <= '0; r_rd_ptr <= '0; r_cnt <= '0;
            // SPI engine idle
            spi_state  <= IDLE;
            sck_o      <= 1'b0;
            mosi_o     <= 1'b0;
            // Bus ack and interrupt cleared
            ack_o      <= 1'b0;
            inta_o     <= 1'b0;
        end else begin
            // ----------------------------------------------------
            // Bus interface – generate single‑cycle acknowledge
            // ----------------------------------------------------
            // Detect start of a new bus cycle
            static logic access_active;
            if (cyc_i && stb_i && !access_active) begin
                ack_o          <= 1'b1;
                access_active   = 1'b1;
            end else begin
                ack_o          <= 1'b0;
                if (!cyc_i || !stb_i) access_active = 1'b0;
            end

            // ----------------------------------------------------
            // Register read/write handling (effective on ack_o)
            // ----------------------------------------------------
            if (ack_o) begin
                // Write operations
                if (we_i) begin
                    unique case (adr_i)
                        2'd0: begin
                            // SPCR – only writable bits are stored; bit4 is forced 1 on read
                            spcr[7:5] <= dat_i[7:5];
                            spcr[3:0] <= dat_i[3:0];
                        end
                        2'd1: begin
                            // SPSR – write‑only clear bits 7 and 6
                            if (dat_i[7]) spsr[7] <= 1'b0; // clear SPIF
                            if (dat_i[6]) spsr[6] <= 1'b0; // clear WCOL
                            // other bits are read‑only
                        end
                        2'd2: begin
                            // SPDR – write to write FIFO
                            if (spcr[6]) begin // SPE = 1
                                if (w_cnt == FIFO_DEPTH) begin
                                    spsr[6] <= 1'b1; // set WCOL
                                end else begin
                                    wfifo[w_wr_ptr] <= dat_i;
                                    w_wr_ptr <= w_wr_ptr + 1'b1;
                                    w_cnt    <= w_cnt + 1'b1;
                                end
                            end
                        end
                        2'd3: begin
                            // SPER – full writeable
                            sper <= dat_i;
                        end
                        default: ;
                    endcase
                end else begin
                    // Read operations – dat_o driven combinationally later
                end
            end

            // ----------------------------------------------------
            // Read data path (combinational)
            // ----------------------------------------------------
            unique case (adr_i)
                2'd0: dat_o = {spcr[7:5], 1'b1, spcr[3:0]}; // MSTR read‑only 1
                2'd1: dat_o = {spsr[7:6], 2'b00, spsr[3:0]};
                2'd2: begin
                    // Return oldest byte from read FIFO (host guarantees not empty)
                    dat_o = rfifo[r_rd_ptr];
                end
                2'd3: dat_o = sper;
                default: dat_o = 8'h00;
            endcase

            // ----------------------------------------------------
            // FIFO pop on read of SPDR
            // ----------------------------------------------------
            if (ack_o && !we_i && (adr_i == 2'd2)) begin
                // host reads SPDR -> remove oldest from read FIFO
                r_rd_ptr <= r_rd_ptr + 1'b1;
                r_cnt    <= r_cnt - 1'b1;
            end

            // ----------------------------------------------------
            // Update SPSR flag bits (derived from FIFO status)
            // ----------------------------------------------------
            spsr[3] <= (w_cnt == FIFO_DEPTH); // WFFULL
            spsr[2] <= (w_cnt == 0);           // WFEMPTY
            spsr[1] <= (r_cnt == FIFO_DEPTH); // RFFULL
            spsr[0] <= (r_cnt == 0);           // RFEMPTY

            // ----------------------------------------------------
            // Extract control bits
            // ----------------------------------------------------
            cpol   = spcr[3];
            cpha   = spcr[2];
            spr    = spcr[1:0];
            espr   = sper[1:0];
            icnt   = sper[7:6];

            // ----------------------------------------------------
            // Period calculation (re‑computed when rate changes)
            // ----------------------------------------------------
            period      = period_from_code({espr, spr});
            half_period = period >> 1;

            // ----------------------------------------------------
            // SPI State Machine
            // ----------------------------------------------------
            spi_state <= spi_next_state;

            // ----------------------------------------------------
            // SCK generation and edge detection
            // ----------------------------------------------------
            if (spcr[6]) begin // SPE == 1
                if (spi_state == IDLE) begin
                    sck_o <= cpol; // rest level
                end
                if (spi_state != IDLE) begin
                    if (sck_cnt == half_period-1) begin
                        sck_o    <= ~sck_o;
                        sck_cnt  <= 0;
                        sck_toggle <= 1'b1;
                    end else begin
                        sck_cnt  <= sck_cnt + 1'b1;
                        sck_toggle <= 1'b0;
                    end
                end else begin
                    sck_cnt  <= 0;
                    sck_toggle <= 1'b0;
                end
            end else begin
                // Core disabled
                sck_o    <= 1'b0;
                sck_cnt  <= 0;
                sck_toggle <= 1'b0;
            end

            // ----------------------------------------------------
            // Transfer handling (performed when SPE=1)
            // ----------------------------------------------------
            // Default mosi_o
            mosi_o <= 1'b0;

            // State transitions
            spi_next_state = spi_state; // default stay

            case (spi_state)
                IDLE: begin
                    if (spcr[6] && (w_cnt != 0)) begin
                        // Load next byte from write FIFO
                        tx_shift   <= wfifo[w_rd_ptr];
                        w_rd_ptr   <= w_rd_ptr + 1'b1;
                        w_cnt      <= w_cnt - 1'b1;
                        bit_cnt    <= 3'd7;
                        rx_shift   <= 8'h00;
                        // Prepare first MOSI bit according to CPHA
                        if (!cpha) mosi_o <= wfifo[w_rd_ptr][7];
                        spi_next_state = TRANSFER;
                    end
                end
                TRANSFER: begin
                    // Action on each SCK edge
                    if (sck_toggle) begin
                        // Determine edge direction
                        if (sck_o != cpol) begin
                            // Leading edge (away from CPOL)
                            // Sample MISO for CPHA=0
                            if (!cpha) begin
                                rx_shift[bit_cnt] <= miso_i;
                            end
                            // For CPHA=1, output new MOSI bit now
                            if (cpha) begin
                                mosi_o <= tx_shift[bit_cnt];
                            end
                        end else begin
                            // Trailing edge (back to CPOL)
                            // Sample MISO for CPHA=1
                            if (cpha) begin
                                rx_shift[bit_cnt] <= miso_i;
                            end
                            // Shift for next bit (CPHA=0)
                            if (!cpha && (bit_cnt != 0)) begin
                                mosi_o <= tx_shift[bit_cnt-1];
                            end
                            // Decrement bit counter after trailing edge
                            if (bit_cnt == 0) begin
                                // Byte transfer complete
                                // Push received byte into read FIFO if space
                                if (r_cnt != FIFO_DEPTH) begin
                                    rfifo[r_wr_ptr] <= rx_shift;
                                    r_wr_ptr <= r_wr_ptr + 1'b1;
                                    r_cnt    <= r_cnt + 1'b1;
                                end
                                // Update block counter for SPIF
                                if (blk_cnt == icnt) begin
                                    spsr[7] <= 1'b1; // set SPIF
                                    blk_cnt <= 0;
                                end else begin
                                    blk_cnt <= blk_cnt + 1'b1;
                                end
                                // Decide next action
                                if (w_cnt != 0) begin
                                    // Load next byte automatically
                                    tx_shift   <= wfifo[w_rd_ptr];
                                    w_rd_ptr   <= w_rd_ptr + 1'b1;
                                    w_cnt      <= w_cnt - 1'b1;
                                    bit_cnt    <= 3'd7;
                                    rx_shift   <= 8'h00;
                                    // Prepare MOSI for next byte
                                    if (!cpha) mosi_o <= wfifo[w_rd_ptr][7];
                                    // stay in TRANSFER
                                end else begin
                                    spi_next_state = IDLE;
                                end
                            end else begin
                                bit_cnt <= bit_cnt - 1'b1;
                            end
                        end
                    end else begin
                        // No edge this cycle – keep MOSI stable
                        if (!cpha && (spi_state == TRANSFER) && (bit_cnt != 0))
                            mosi_o <= tx_shift[bit_cnt];
                        if (cpha && (spi_state == TRANSFER) && (bit_cnt != 0))
                            mosi_o <= tx_shift[bit_cnt];
                    end
                end
                default: spi_next_state = IDLE;
            endcase

            // ----------------------------------------------------
            // Interrupt output
            // ----------------------------------------------------
            // inta_o may be delayed one cycle
            inta_o <= spsr[7] && spcr[7];

        end
    end

    // ------------------------------------------------------------
    // End of module
    // ------------------------------------------------------------
endmodule
