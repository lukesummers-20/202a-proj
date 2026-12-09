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
    // -----------------------------------------------------------------
    // Register definitions
    // -----------------------------------------------------------------
    logic [7:0] spcr;   // control register
    logic [7:0] sper;   // extension register
    logic        spif;   // interrupt flag
    logic        wcol;   // write collision flag

    // -----------------------------------------------------------------
    // FIFO definitions (4‑entry)
    // -----------------------------------------------------------------
    localparam FIFO_W = 2; // log2(4)
    logic [7:0] wr_fifo [3:0];
    logic [7:0] rd_fifo [3:0];
    logic [FIFO_W-1:0] wr_head, wr_tail, rd_head, rd_tail;
    logic [2:0]       wr_cnt, rd_cnt; // 0‑4

    // -----------------------------------------------------------------
    // SPI shift registers and bit counter
    // -----------------------------------------------------------------
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;
    logic [2:0] bit_cnt;      // 0‑7

    // -----------------------------------------------------------------
    // Clock‑divider for SPI clock generation
    // -----------------------------------------------------------------
    logic [12:0] period_cycles;   // up to 4096
    logic [12:0] half_period;
    logic [12:0] div_cnt;

    // -----------------------------------------------------------------
    // Transfer state machine
    // -----------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE,
        ACTIVE
    } t_state;
    t_state     state, state_nxt;

    // -----------------------------------------------------------------
    // Miscellaneous
    // -----------------------------------------------------------------
    logic        spe;            // core enable (spcr[6])
    logic        spe_prev;
    logic        cpol;           // spcr[3]
    logic        cpha;           // spcr[2]
    logic [1:0]  icnt;           // sper[7:6]
    logic [1:0]  block_cnt;      // counts transfers inside a block

    // -----------------------------------------------------------------
    // Helper: period lookup (ESPR<<2 | SPR)
    // -----------------------------------------------------------------
    function automatic logic [12:0] period_from_code(input logic [3:0] code);
        case (code)
            4'b0000: period_from_code = 13'd2;
            4'b0001: period_from_code = 13'd4;
            4'b0010: period_from_code = 13'd8;
            4'b0011: period_from_code = 13'd32;
            4'b0100: period_from_code = 13'd64;
            4'b0101: period_from_code = 13'd16;
            4'b0110: period_from_code = 13'd128;
            4'b0111: period_from_code = 13'd256;
            4'b1000: period_from_code = 13'd512;
            4'b1001: period_from_code = 13'd1024;
            4'b1010: period_from_code = 13'd2048;
            4'b1011: period_from_code = 13'd4096;
            default: period_from_code = 13'd2;
        endcase
    endfunction

    // -----------------------------------------------------------------
    // Asynchronous reset
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // registers
            spcr               <= 8'h10;
            sper               <= 8'h00;
            spif               <= 1'b0;
            wcol               <= 1'b0;
            // FIFOs
            wr_head            <= '0;
            wr_tail            <= '0;
            wr_cnt             <= 3'd0;
            rd_head            <= '0;
            rd_tail            <= '0;
            rd_cnt             <= 3'd0;
            // SPI engine
            state              <= IDLE;
            sck_o              <= 1'b0;
            mosi_o             <= 1'b0;
            tx_shift           <= 8'b0;
            rx_shift           <= 8'b0;
            bit_cnt            <= 3'd0;
            div_cnt            <= 13'd0;
            // misc
            spe_prev           <= 1'b0;
            block_cnt          <= 2'd0;
            // bus
            ack_o              <= 1'b0;
            dat_o              <= 8'b0;
            inta_o             <= 1'b0;
        end else begin
            // -----------------------------------------------------------------
            // Bus handling – acknowledge and read/write actions
            // -----------------------------------------------------------------
            if (cyc_i && stb_i) begin
                ack_o <= 1'b1;
                // write actions
                if (we_i) begin
                    unique case (adr_i)
                        2'b00: begin // SPCR
                            spcr[7]   <= dat_i[7]; // SPIE
                            spcr[6]   <= dat_i[6]; // SPE
                            spcr[5]   <= dat_i[5]; // reserved
                            // bit4 (MSTR) is read‑only, ignore write
                            spcr[3]   <= dat_i[3]; // CPOL
                            spcr[2]   <= dat_i[2]; // CPHA
                            spcr[1:0] <= dat_i[1:0]; // SPR
                        end
                        2'b01: begin // SPSR – clear flags
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                            // other bits ignored
                        end
                        2'b10: begin // SPDR – write FIFO
                            if (wr_cnt == 4) begin
                                wcol <= 1'b1; // write collision
                            end else begin
                                wr_fifo[wr_head] <= dat_i;
                                wr_head <= (wr_head + 1'b1) & 2'b11;
                                wr_cnt <= wr_cnt + 1'b1;
                            end
                        end
                        2'b11: begin // SPER
                            sper[7:6] <= dat_i[7:6]; // ICNT
                            sper[5:2] <= dat_i[5:2]; // reserved
                            sper[1:0] <= dat_i[1:0]; // ESPR
                        end
                        default: ;
                    endcase
                end else begin
                    // read actions – capture data for dat_o
                    unique case (adr_i)
                        2'b00: begin // SPCR – MSTR forced to 1
                            dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        end
                        2'b01: begin // SPSR
                            dat_o <= {spif,
                                      wcol,
                                      2'b00,
                                      (wr_cnt == 4), // WFFULL
                                      (wr_cnt == 0), // WFEMPTY
                                      (rd_cnt == 4), // RFFULL
                                      (rd_cnt == 0)}; // RFEMPTY
                        end
                        2'b10: begin // SPDR – read FIFO
                            if (rd_cnt != 0) begin
                                dat_o <= rd_fifo[rd_tail];
                                rd_tail <= (rd_tail + 1'b1) & 2'b11;
                                rd_cnt <= rd_cnt - 1'b1;
                            end else begin
                                dat_o <= 8'b0;
                            end
                        end
                        2'b11: begin // SPER
                            dat_o <= sper;
                        end
                        default: dat_o <= 8'b0;
                    endcase
                end
            end else begin
                ack_o <= 1'b0;
            end

            // -----------------------------------------------------------------
            // Extract frequently used signals
            // -----------------------------------------------------------------
            spe    = spcr[6];
            cpol   = spcr[3];
            cpha   = spcr[2];
            icnt   = sper[7:6];

            // -----------------------------------------------------------------
            // Handling enable/disable transitions
            // -----------------------------------------------------------------
            if (!spe) begin
                // core disabled – clear everything
                sck_o          <= 1'b0;
                mosi_o         <= 1'b0;
                state          <= IDLE;
                div_cnt        <= 13'd0;
                bit_cnt        <= 3'd0;
                block_cnt      <= 2'd0;
                spif           <= 1'b0;
                // empty FIFOs
                wr_head        <= '0;
                wr_tail        <= '0;
                wr_cnt         <= 3'd0;
                rd_head        <= '0;
                rd_tail        <= '0;
                rd_cnt         <= 3'd0;
            end else begin
                // core enabled – idle clock level is CPOL when not transferring
                if (state == IDLE && (wr_cnt != 0)) begin
                    // start new transfer
                    state      <= ACTIVE;
                    // load tx byte and pop write FIFO
                    tx_shift   <= wr_fifo[wr_tail];
                    wr_tail    <= (wr_tail + 1'b1) & 2'b11;
                    wr_cnt     <= wr_cnt - 1'b1;
                    // initialise shift registers
                    rx_shift   <= 8'b0;
                    bit_cnt    <= 3'd0;
                    // initialise clock generator
                    period_cycles <= period_from_code({sper[7:6], spcr[1:0]});
                    half_period   <= period_from_code({sper[7:6], spcr[1:0]}) >> 1;
                    div_cnt       <= (period_from_code({sper[7:6], spcr[1:0]}) >> 1) - 1;
                    sck_o         <= cpol; // start from idle level
                    // set MOSI for CPHA==0 (first bit must be present)
                    if (!cpha) mosi_o <= tx_shift[7];
                end else if (state == ACTIVE) begin
                    // SPI clock generation
                    if (div_cnt == 0) begin
                        // toggle SCK
                        sck_o <= ~sck_o;
                        div_cnt <= half_period - 1;
                        // Determine edge type after toggle
                        // leading edge when new level != CPOL
                        logic leading_edge;
                        leading_edge = (sck_o != cpol); // sck_o is new level
                        // Perform actions on edge
                        if (leading_edge) begin
                            // leading edge
                            if (!cpha) begin
                                // sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end else begin
                                // output MOSI
                                mosi_o <= tx_shift[7-bit_cnt];
                            end
                        end else begin
                            // trailing edge
                            if (!cpha) begin
                                // output MOSI
                                mosi_o <= tx_shift[7-bit_cnt];
                            end else begin
                                // sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end
                            // after trailing edge advance bit counter
                            if (bit_cnt == 3'd7) begin
                                // transfer finished
                                state <= IDLE;
                                // push received byte into read FIFO (host guarantees space)
                                rd_fifo[rd_head] <= rx_shift;
                                rd_head <= (rd_head + 1'b1) & 2'b11;
                                rd_cnt <= rd_cnt + 1'b1;
                                // SPIF handling
                                if (block_cnt == icnt) begin
                                    spif <= 1'b1;
                                    block_cnt <= 2'd0;
                                end else begin
                                    block_cnt <= block_cnt + 1'b1;
                                end
                                // restore idle clock level
                                sck_o <= cpol;
                                // mosi_o left unchanged (don’t care)
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end
                    end else begin
                        div_cnt <= div_cnt - 1'b1;
                    end
                end
            end

            // -----------------------------------------------------------------
            // Interrupt output (may be delayed one cycle – this is fine)
            // -----------------------------------------------------------------
            inta_o <= spif && spcr[7];

            // -----------------------------------------------------------------
            // Store previous SPE for edge detection (not strictly needed later)
            // -----------------------------------------------------------------
            spe_prev <= spe;
        end
    end

endmodule
