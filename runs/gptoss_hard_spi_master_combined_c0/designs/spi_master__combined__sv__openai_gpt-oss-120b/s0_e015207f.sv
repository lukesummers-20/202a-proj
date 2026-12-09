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
    // Bus acknowledge (B1/B2)
    // ------------------------------------------------------------
    logic ack_d;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) ack_d <= 1'b0;
        else       ack_d <= cyc_i && stb_i;
    end
    assign ack_o = cyc_i && stb_i && !ack_d;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    // SPCR
    logic [7:0] spcr_reg;
    // reset 0x10
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) spcr_reg <= 8'h10;
        else if (cyc_i && stb_i && we_i && (adr_i == 2'd0) && ack_o) begin
            // write; bit4 (MSTR) is ignored on write, but stored for read‑back as 1
            spcr_reg[7:5] <= dat_i[7:5];
            spcr_reg[3:0] <= dat_i[3:0]; // includes CPOL, CPHA, SPR
        end
    end

    // SPER
    logic [7:0] sper_reg;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) sper_reg <= 8'h00;
        else if (cyc_i && stb_i && we_i && (adr_i == 2'd3) && ack_o) begin
            sper_reg <= dat_i;
        end
    end

    // ------------------------------------------------------------
    // Write FIFO (4 entries)
    // ------------------------------------------------------------
    typedef struct packed {
        logic [7:0] data;
    } fifo_entry_t;

    fifo_entry_t wfifo [0:3];
    logic [1:0] wwr_ptr, wrd_ptr; // write/read pointers
    logic [2:0] wcnt; // 0..4
    // push
    logic wfull, wempty;
    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    // push logic (write to SPDR)
    logic wpush;
    fifo_entry_t wpush_data;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wwr_ptr <= 2'd0;
            wrd_ptr <= 2'd0;
            wcnt    <= 3'd0;
        end else begin
            // push
            if (wpush) begin
                wfifo[wwr_ptr] <= wpush_data;
                wwr_ptr <= wwr_ptr + 2'd1;
                wcnt    <= wcnt + 3'd1;
            end
            // pop (when transfer finishes)
            if (wcnt != 3'd0 && transfer_done) begin
                wrd_ptr <= wrd_ptr + 2'd1;
                wcnt    <= wcnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // Read FIFO (4 entries)
    // ------------------------------------------------------------
    fifo_entry_t rfifo [0:3];
    logic [1:0] rwr_ptr, rrd_ptr;
    logic [2:0] rcnt; // 0..4
    logic rfull, rempty;
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);
    // push (receive byte)
    logic rpush;
    fifo_entry_t rpush_data;
    // pop (read SPDR)
    logic rpop;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rwr_ptr <= 2'd0;
            rrd_ptr <= 2'd0;
            rcnt    <= 3'd0;
        end else begin
            // push
            if (rpush) begin
                rfifo[rwr_ptr] <= rpush_data;
                rwr_ptr <= rwr_ptr + 2'd1;
                rcnt    <= rcnt + 3'd1;
            end
            // pop
            if (rpop) begin
                rrd_ptr <= rrd_ptr + 2'd1;
                rcnt    <= rcnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // SPSR bits (status)
    // ------------------------------------------------------------
    logic spif, wcol;
    // SPIF set after a block of (ICNT+1) transfers
    logic [2:0] block_cnt; // 0..ICNT
    logic icnt; // part of ICNT[1:0] (0..3)
    assign icnt = sper_reg[7:6]; // upper two bits of ICNT

    // update block counter when a transfer completes
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif      <= 1'b0;
            block_cnt <= 3'd0;
        end else if (!spcr_reg[6]) begin // SPE=0 clears SPIF, reset block counter
            spif      <= 1'b0;
            block_cnt <= 3'd0;
        end else if (transfer_done) begin
            if (block_cnt == icnt) begin
                spif      <= 1'b1;
                block_cnt <= 3'd0;
            end else begin
                block_cnt <= block_cnt + 3'd1;
            end
        end
    end

    // WCOL set on write collision
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) wcol <= 1'b0;
        else if (!spcr_reg[6]) wcol <= 1'b0; // cleared when core disabled
        else if (cyc_i && stb_i && we_i && (adr_i == 2'd2) && ack_o && wfull) begin
            wcol <= 1'b1; // collision
        end else if (cyc_i && stb_i && we_i && (adr_i == 2'd1) && ack_o && dat_i[6]) begin
            wcol <= 1'b0; // clear by write to SPSR
        end
    end

    // ------------------------------------------------------------
    // Bus read data (B3)
    // ------------------------------------------------------------
    always_comb begin
        case (adr_i)
            2'd0: dat_o = {spcr_reg[7:5], 1'b1, spcr_reg[3:0]}; // MSTR forced 1
            2'd1: dat_o = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2: dat_o = rempty ? 8'h00 : rfifo[rrd_ptr].data; // host guarantees not empty when reading
            2'd3: dat_o = sper_reg;
            default: dat_o = 8'h00;
        endcase
    end

    // ----------------------------------------------------------------
    // SPDR write handling (push into write FIFO)
    // ----------------------------------------------------------------
    assign wpush      = cyc_i && stb_i && we_i && (adr_i == 2'd2) && ack_o && spcr_reg[6] && !wfull;
    assign wpush_data = fifo_entry_t'(dat_i);

    // ----------------------------------------------------------------
    // SPDR read handling (pop from read FIFO)
    // ----------------------------------------------------------------
    assign rpop = cyc_i && stb_i && !we_i && (adr_i == 2'd2) && ack_o && !rempty;

    // ----------------------------------------------------------------
    // SPI Clock generation and transfer state machine
    // ----------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE,
        ACTIVE
    } spi_state_t;
    spi_state_t spi_state, spi_state_nxt;

    // Rate code to period table (full period in clk cycles)
    function automatic int period_from_code(input logic [3:0] code);
        case (code)
            4'd0: period_from_code = 2;
            4'd1: period_from_code = 4;
            4'd2: period_from_code = 8;
            4'd3: period_from_code = 32;
            4'd4: period_from_code = 64;
            4'd5: period_from_code = 16;
            4'd6: period_from_code = 128;
            4'd7: period_from_code = 256;
            4'd8: period_from_code = 512;
            4'd9: period_from_code = 1024;
            4'd10: period_from_code = 2048;
            4'd11: period_from_code = 4096;
            default: period_from_code = 2; // never used
        endcase
    endfunction

    logic [3:0] rate_code;
    assign rate_code = {sper_reg[1:0], spcr_reg[1:0]};

    int period;          // full period in clk cycles
    int half_period;     // half period
    always_comb begin
        period     = period_from_code(rate_code);
        half_period = period >> 1; // period always even per table
    end

    // shift registers
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;

    // counters
    logic [2:0] bit_cnt;       // 0..7
    int        clk_cnt;        // counts clk cycles within half period
    logic      edge_leading;   // 1 when current toggle is leading edge

    // transfer_done flag
    logic transfer_done;

    // State machine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spi_state   <= IDLE;
            sck_o       <= 1'b0;
            mosi_o      <= 1'b0;
            tx_shift    <= 8'h00;
            rx_shift    <= 8'h00;
            bit_cnt     <= 3'd0;
            clk_cnt     <= 0;
            edge_leading<= 1'b0;
            transfer_done <= 1'b0;
        end else begin
            // default no done
            transfer_done <= 1'b0;

            case (spi_state)
                IDLE: begin
                    sck_o <= spcr_reg[3]; // CPOL
                    // start new transfer if enabled and data pending
                    if (spcr_reg[6] && (wcnt != 3'd0)) begin
                        // dequeue from write FIFO
                        tx_shift <= wfifo[wrd_ptr].data;
                        // prepare MOSI for CPHA=0 (first bit must be present before first leading edge)
                        if (!spcr_reg[2]) mosi_o <= wfifo[wrd_ptr].data[7];
                        bit_cnt  <= 3'd0;
                        clk_cnt  <= 0;
                        spi_state <= ACTIVE;
                    end else begin
                        spi_state <= IDLE;
                    end
                end
                ACTIVE: begin
                    // clock divider
                    if (clk_cnt == half_period-1) begin
                        // toggle sck
                        sck_o       <= ~sck_o;
                        clk_cnt     <= 0;
                        edge_leading <= (sck_o == spcr_reg[3]); // before toggle was CPOL => leading

                        // Edge actions
                        if (edge_leading) begin
                            // Leading edge
                            if (spcr_reg[2] == 1'b0) begin
                                // CPHA = 0 : sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end else begin
                                // CPHA = 1 : output MOSI
                                mosi_o <= tx_shift[7-bit_cnt];
                            end
                        end else begin
                            // Trailing edge
                            if (spcr_reg[2] == 1'b0) begin
                                // CPHA = 0 : prepare next MOSI bit (if any)
                                if (bit_cnt < 3'd7)
                                    mosi_o <= tx_shift[6-bit_cnt];
                            end else begin
                                // CPHA = 1 : sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end
                            // advance bit counter
                            if (bit_cnt == 3'd7) begin
                                // byte complete
                                transfer_done <= 1'b1;
                                // push received byte into read FIFO
                                rpush        <= 1'b1;
                                rpush_data   <= fifo_entry_t'(rx_shift);
                                // pop write FIFO (will be done in separate block)
                                // stay in ACTIVE state to possibly start next byte after half‑period gap
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end else begin
                        clk_cnt <= clk_cnt + 1;
                    end

                    // If transfer finished and write FIFO empty, go idle
                    if (transfer_done && (wcnt == 3'd0)) begin
                        spi_state <= IDLE;
                    end
                end
                default: spi_state <= IDLE;
            endcase
        end
    end

    // ----------------------------------------------------------------
    // FIFO pop after transfer complete (pop write FIFO)
    // ----------------------------------------------------------------
    // The pop is performed by asserting transfer_done flag; actual pointer update
    // is done in FIFO block above (pop when transfer_done is true).

    // ----------------------------------------------------------------
    // Interrupt request (inta_o)
    // ----------------------------------------------------------------
    logic spi_int;
    assign spi_int = spif && spcr_reg[7]; // SPIF && SPIE
    // allow 1‑cycle delay
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else        inta_o <= spi_int;
    end

    // ----------------------------------------------------------------
    // Write to SPSR (clear flags)
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // already cleared above
        end else if (cyc_i && stb_i && we_i && (adr_i == 2'd1) && ack_o) begin
            if (dat_i[7]) spif <= 1'b0; // clear SPIF
            if (dat_i[6]) wcol <= 1'b0; // clear WCOL
        end
    end

    // ----------------------------------------------------------------
    // Ensure that when SPE=0 FIFOs are emptied and flags cleared
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // already handled by resets above
        end else if (!spcr_reg[6]) begin // SPE cleared
            // empty FIFOs
            wwr_ptr <= 2'd0; wrd_ptr <= 2'd0; wcnt <= 3'd0;
            rwr_ptr <= 2'd0; rrd_ptr <= 2'd0; rcnt <= 3'd0;
            // clear flags
            spif    <= 1'b0;
            wcol    <= 1'b0;
            block_cnt <= 3'd0;
        end
    end

    // ----------------------------------------------------------------
    // Force sck_o to CPOL when disabled (spec says 0, but CPOL may be 1)
    // We'll follow the spec that sck_o = 0 when SPE=0, independent of CPOL.
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) sck_o <= 1'b0;
        else if (!spcr_reg[6]) sck_o <= 1'b0;
    end

endmodule
