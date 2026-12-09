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
    //===================================================================
    // Bus handling (single‑cycle acknowledge)
    //===================================================================
    logic ack_r;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)               ack_r <= 1'b0;
        else if (cyc_i && stb_i)  ack_r <= ~ack_r;   // toggle -> 1‑cycle pulse
        else                       ack_r <= 1'b0;
    end
    assign ack_o = ack_r;

    //===================================================================
    // Registers
    //===================================================================
    // SPCR : control
    logic [7:0] spcr;
    // SPE is bit 6, SPIE bit7, CPOL bit3, CPHA bit2, SPR bits[1:0]
    // MSTR (bit4) is hard‑wired to 1 when read.
    // Reset value 0x10
    // SPER : extension
    logic [7:0] sper;
    // SPSR : status (read‑only, write clears bits)
    logic spif, wcol;
    // Interrupt request
    assign inta_o = spif && spcr[7];

    //===================================================================
    // FIFO definitions (4‑entry, 8‑bit)
    //===================================================================
    // Write FIFO
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_wr_ptr, wf_rd_ptr;
    logic [2:0] wf_cnt; // 0‑4
    // Read FIFO
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_wr_ptr, rf_rd_ptr;
    logic [2:0] rf_cnt; // 0‑4

    // FIFO flag helpers
    logic wf_full; assign wf_full = (wf_cnt == 3'd4);
    logic wf_empty; assign wf_empty = (wf_cnt == 3'd0);
    logic rf_full; assign rf_full = (rf_cnt == 3'd4);
    logic rf_empty; assign rf_empty = (rf_cnt == 3'd0);

    //===================================================================
    // Bus read data register
    //===================================================================
    logic [7:0] dat_o_r;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) dat_o_r <= 8'h00;
        else if (ack_r && !we_i) begin
            case (adr_i)
                2'b00: dat_o_r <= spcr | 8'h10;               // MSTR forced to 1
                2'b01: dat_o_r <= {spif, wcol, 2'b0,
                                    wf_full, wf_empty,
                                    rf_full, rf_empty};
                2'b10: begin
                    dat_o_r <= rf_mem[rf_rd_ptr];
                    // pop read FIFO
                    if (!rf_empty) begin
                        rf_rd_ptr <= rf_rd_ptr + 2'b01;
                        rf_cnt    <= rf_cnt - 3'd1;
                    end
                end
                2'b11: dat_o_r <= sper;
                default: dat_o_r <= 8'h00;
            endcase
        end
    end
    assign dat_o = dat_o_r;

    //===================================================================
    // Bus write handling
    //===================================================================
    // Write to SPCR, SPER, SPSR (clear), SPDR (write FIFO)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            // clear FIFOs
            wf_wr_ptr <= 2'b00; wf_rd_ptr <= 2'b00; wf_cnt <= 3'd0;
            rf_wr_ptr <= 2'b00; rf_rd_ptr <= 2'b00; rf_cnt <= 3'd0;
        end else begin
            // clears on SPE de‑assertion
            if (!spcr[6]) begin
                spif <= 1'b0;
                wcol <= 1'b0;
                wf_wr_ptr <= 2'b00; wf_rd_ptr <= 2'b00; wf_cnt <= 3'd0;
                rf_wr_ptr <= 2'b00; rf_rd_ptr <= 2'b00; rf_cnt <= 3'd0;
            end

            if (ack_r && we_i) begin
                case (adr_i)
                    2'b00: begin
                        // write SPCR – only store, MSTR forced to 1 on read
                        spcr <= dat_i;
                    end
                    2'b01: begin
                        // clear flags as requested
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'b10: begin
                        // write data – push to write FIFO if not full
                        if (!wf_full) begin
                            wf_mem[wf_wr_ptr] <= dat_i;
                            wf_wr_ptr <= wf_wr_ptr + 2'b01;
                            wf_cnt    <= wf_cnt + 3'd1;
                        end else begin
                            // overflow – set WCOL, FIFO contents become undefined
                            wcol <= 1'b1;
                            // leave FIFO unchanged (unspecified)
                        end
                    end
                    2'b11: begin
                        sper <= dat_i;
                    end
                endcase
            end
        end
    end

    //===================================================================
    // Rate‑code to clock‑period conversion (full period in clk cycles)
    //===================================================================
    function automatic int get_period (input logic [3:0] code);
        case (code)
            4'b0000: get_period = 2;
            4'b0001: get_period = 4;
            4'b0010: get_period = 8;
            4'b0011: get_period = 32;
            4'b0100: get_period = 64;
            4'b0101: get_period = 16;
            4'b0110: get_period = 128;
            4'b0111: get_period = 256;
            4'b1000: get_period = 512;
            4'b1001: get_period = 1024;
            4'b1010: get_period = 2048;
            4'b1011: get_period = 4096;
            default: get_period = 2;
        endcase
    endfunction

    //===================================================================
    // SPI engine
    //===================================================================
    typedef enum logic [1:0] {
        ST_IDLE,
        ST_LOAD,
        ST_BIT
    } spi_state_t;

    spi_state_t spi_state, spi_state_nxt;

    // Shift registers and counters
    logic [7:0] tx_shift, rx_shift;
    logic [2:0] bit_cnt;          // 0..7
    logic       cpol, cpha;
    logic [11:0] half_cnt;       // up to 4096/2 = 2048 (needs 12 bits)
    logic [11:0] half_period;    // half of full period
    logic       sck_reg;
    logic       sck_tick;         // one half‑period elapsed

    // Transfer‑completion counter for SPIF
    logic [1:0] icnt;                // ICNT from sper[7:6]
    logic [2:0] block_cnt;           // counts transfers in current block

    // Next‑state combinational logic
    always_comb begin
        spi_state_nxt = spi_state;
        case (spi_state)
            ST_IDLE: begin
                if (spcr[6] && !wf_empty)            // SPE enabled & data pending
                    spi_state_nxt = ST_LOAD;
            end
            ST_LOAD: begin
                spi_state_nxt = ST_BIT;                // after loading byte, start bit handling
            end
            ST_BIT: begin
                if (bit_cnt == 3'd7 && sck_tick && (sck_reg == cpol)) // last trailing edge completed
                    spi_state_nxt = ST_IDLE;
            end
        endcase
    end

    // Sequential part
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spi_state   <= ST_IDLE;
            sck_reg     <= 1'b0;
            half_cnt    <= 12'd0;
            half_period <= 12'd0;
            tx_shift    <= 8'h00;
            rx_shift    <= 8'h00;
            bit_cnt     <= 3'd0;
            cpol        <= 1'b0;
            cpha        <= 1'b0;
            icnt        <= 2'b00;
            block_cnt   <= 3'd0;
        end else begin
            // capture control bits each cycle (they may change only when SPE=0)
            cpol <= spcr[3];
            cpha <= spcr[2];
            icnt <= sper[7:6];

            // default: no tick
            sck_tick <= 1'b0;

            // State machine actions
            case (spi_state)
                ST_IDLE: begin
                    sck_reg <= cpol;                       // idle level
                    // if leaving idle because of new transfer, latch period
                    if (spi_state_nxt == ST_LOAD) begin
                        int full = get_period({sper[7:6], spcr[1:0]});
                        half_period <= full >> 1;          // integer divide by 2
                        half_cnt    <= (full >> 1) - 1;    // count down to zero
                    end
                end
                ST_LOAD: begin
                    // pop write FIFO
                    tx_shift <= wf_mem[wf_rd_ptr];
                    wf_rd_ptr <= wf_rd_ptr + 2'b01;
                    wf_cnt    <= wf_cnt - 3'd1;
                    // start with MSB on MOSI (CPHA=0) or wait for leading edge (CPHA=1)
                    if (!cpha) mosi_o <= wf_mem[wf_rd_ptr][7];
                    bit_cnt  <= 3'd0;
                    rx_shift <= 8'h00;
                    // prepare first half‑period
                    sck_reg <= cpol;               // start at idle level
                    // half‑period counter already loaded above
                end
                ST_BIT: begin
                    // count half‑periods
                    if (half_cnt == 12'd0) begin
                        sck_reg   <= ~sck_reg;          // toggle clock
                        sck_tick  <= 1'b1;              // indicate edge
                        half_cnt  <= half_period - 1;   // reload
                    end else begin
                        half_cnt <= half_cnt - 1;
                    end

                    // Edge actions (executed when a toggle occurs)
                    if (sck_tick) begin
                        if (sck_reg != cpol) begin
                            // *** Leading edge ***
                            if (cpha) begin
                                // CPHA=1 : put current bit on MOSI now
                                mosi_o <= tx_shift[7-bit_cnt];
                            end else begin
                                // CPHA=0 : sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end
                        end else begin
                            // *** Trailing edge ***
                            if (cpha) begin
                                // CPHA=1 : sample MISO here
                                rx_shift[7-bit_cnt] <= miso_i;
                            end else begin
                                // CPHA=0 : shift to next bit
                                if (bit_cnt < 3'd7) begin
                                    mosi_o <= tx_shift[7-(bit_cnt+1)];
                                end
                            end
                            // advance bit counter after trailing edge
                            if (bit_cnt < 3'd7) begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end else begin
                                // byte transfer completed
                                // push received byte into read FIFO (if space)
                                if (!rf_full) begin
                                    rf_mem[rf_wr_ptr] <= rx_shift;
                                    rf_wr_ptr <= rf_wr_ptr + 2'b01;
                                    rf_cnt    <= rf_cnt + 3'd1;
                                end
                                // SPIF handling
                                if (block_cnt == icnt) begin
                                    spif      <= 1'b1;
                                    block_cnt <= 3'd0;
                                end else begin
                                    block_cnt <= block_cnt + 3'd1;
                                end
                            end
                        end
                    end
                end
            endcase
            spi_state <= spi_state_nxt;
            // drive output clock
            sck_o <= sck_reg;
        end
    end

endmodule
