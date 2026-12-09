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
    // --------------------------------------------------------------------
    // Register definitions
    // --------------------------------------------------------------------
    localparam int WR_FIFO_DEPTH = 4;
    localparam int RD_FIFO_DEPTH = 4;

    // SPCR: Control register
    logic [7:0] spcr_q, spcr_n;
    // SPER: Extension register
    logic [7:0] sper_q, sper_n;
    // Status bits
    logic       spif_q, spif_n;   // interrupt flag
    logic       wcol_q, wcol_n;   // write collision flag

    // --------------------------------------------------------------------
    // Write FIFO (bytes to transmit)
    // --------------------------------------------------------------------
    logic [7:0] wr_fifo [0:WR_FIFO_DEPTH-1];
    logic [$clog2(WR_FIFO_DEPTH):0] wr_cnt_q, wr_cnt_n;   // 0-4
    logic [$clog2(WR_FIFO_DEPTH)-1:0] wr_head_q, wr_head_n;
    logic [$clog2(WR_FIFO_DEPTH)-1:0] wr_tail_q, wr_tail_n;

    // --------------------------------------------------------------------
    // Read FIFO (bytes received)
    // --------------------------------------------------------------------
    logic [7:0] rd_fifo [0:RD_FIFO_DEPTH-1];
    logic [$clog2(RD_FIFO_DEPTH):0] rd_cnt_q, rd_cnt_n;   // 0-4
    logic [$clog2(RD_FIFO_DEPTH)-1:0] rd_head_q, rd_head_n;
    logic [$clog2(RD_FIFO_DEPTH)-1:0] rd_tail_q, rd_tail_n;

    // --------------------------------------------------------------------
    // Bus interface
    // --------------------------------------------------------------------
    logic        bus_access;
    logic        ack_r, ack_n;
    logic [7:0]  bus_rdata, bus_wdata;
    logic        rd_fifo_pop;
    logic        wr_fifo_push;
    logic [7:0]  wr_fifo_wdata;

    // --------------------------------------------------------------------
    // SPI engine
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_LOAD, ST_TRANSFER} spi_state_t;
    spi_state_t  spi_state_q, spi_state_n;

    // Shift registers
    logic [7:0]  shift_out_q, shift_out_n;
    logic [7:0]  shift_in_q , shift_in_n ;
    logic [2:0]  bit_cnt_q , bit_cnt_n ;   // 0-8 (9 is ok for detection)

    // Clock divider
    function automatic int period_from_code (input logic [3:0] code);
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
            default: period_from_code = 2;
        endcase
    endfunction

    logic [11:0] period_q, period_n;          // max 4096 fits in 12 bits
    logic [11:0] half_period_q, half_period_n;
    logic [11:0] clk_div_cnt_q, clk_div_cnt_n; // counts 0 .. period-1

    // Transfer counter for SPIF block
    logic [1:0] icnt_q, icnt_n;                // from SPER[7:6]
    logic [1:0] block_cnt_q, block_cnt_n;      // counts transfers modulo (ICNT+1)

    // --------------------------------------------------------------------
    // Combinational: bus access detection
    // --------------------------------------------------------------------
    assign bus_access = cyc_i && stb_i;

    // --------------------------------------------------------------------
    // Bus read data multiplexing
    // --------------------------------------------------------------------
    always_comb begin
        bus_rdata = 8'h00;
        rd_fifo_pop = 1'b0;
        case (adr_i)
            2'd0: begin // SPCR
                bus_rdata = {spcr_q[7:5], 1'b1, spcr_q[3:0]}; // MSTR forced to 1
            end
            2'd1: begin // SPSR
                bus_rdata = {spif_q, wcol_q, 2'b00,
                             (wr_cnt_q == WR_FIFO_DEPTH), // WFFULL
                             (wr_cnt_q == 0),              // WFEMPTY
                             (rd_cnt_q == RD_FIFO_DEPTH), // RFFULL
                             (rd_cnt_q == 0)};            // RFEMPTY
            end
            2'd2: begin // SPDR
                if (rd_cnt_q != 0) begin
                    bus_rdata = rd_fifo[rd_head_q];
                    rd_fifo_pop = 1'b1;   // pop on read
                end else begin
                    bus_rdata = 8'h00;   // undefined, host guarantees not empty
                end
            end
            2'd3: begin // SPER
                bus_rdata = sper_q;
            end
            default: bus_rdata = 8'h00;
        endcase
    end

    // --------------------------------------------------------------------
    // Bus write handling
    // --------------------------------------------------------------------
    always_comb begin
        // default next-state values
        spcr_n       = spcr_q;
        sper_n       = sper_q;
        wr_fifo_push = 1'b0;
        wr_fifo_wdata= 8'h00;
        wcol_n       = wcol_q;
        spif_n       = spif_q;
        // ACK logic
        ack_n = ack_r;
        // FIFO updates default
        wr_cnt_n    = wr_cnt_q;
        wr_head_n   = wr_head_q;
        wr_tail_n   = wr_tail_q;
        rd_cnt_n    = rd_cnt_q;
        rd_head_n   = rd_head_q;
        rd_tail_n   = rd_tail_q;

        if (bus_access) begin
            // generate ack in this cycle (B1)
            if (!ack_r) ack_n = 1'b1;

            if (we_i) begin
                case (adr_i)
                    2'd0: begin // SPCR write
                        // bits 7:5 writable, bit4 forced to 1 on read only
                        spcr_n[7:5] = dat_i[7:5];
                        spcr_n[3:0] = dat_i[3:0];
                        // preserve reserved bit5 and other bits as is
                        // note: MSTR bit4 ignored on write, kept as 0 (read forces 1)
                    end
                    2'd1: begin // SPSR write - clear flags
                        if (dat_i[7]) spif_n = 1'b0;
                        if (dat_i[6]) wcol_n = 1'b0;
                    end
                    2'd2: begin // SPDR write
                        if (wr_cnt_q == WR_FIFO_DEPTH) begin
                            // write collision
                            wcol_n = 1'b1;
                        end else begin
                            wr_fifo_push  = 1'b1;
                            wr_fifo_wdata = dat_i;
                        end
                    end
                    2'd3: begin // SPER write
                        sper_n = dat_i;
                    end
                endcase
            end
        end
    end

    // --------------------------------------------------------------------
    // FIFO logic
    // --------------------------------------------------------------------
    // Write FIFO push
    always_comb begin
        if (wr_fifo_push) begin
            // push data
            wr_cnt_n   = wr_cnt_q + 1'b1;
            wr_tail_n  = (wr_tail_q + 1'b1) % WR_FIFO_DEPTH;
        end
    end

    // Write FIFO read (pop for transmit)
    // Pop occurs in SPI engine when a transfer is started.

    // Read FIFO push (received byte)
    // Pop already handled in bus read section.

    // --------------------------------------------------------------------
    // ACK generation (single-cycle pulse)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_r <= 1'b0;
        end else begin
            ack_r <= ack_n;
        end
    end
    assign ack_o = ack_r;

    // --------------------------------------------------------------------
    // Register sequential updates
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q      <= 8'h10;
            sper_q      <= 8'h00;
            spif_q      <= 1'b0;
            wcol_q      <= 1'b0;
            // FIFO resets
            wr_cnt_q    <= 0;
            wr_head_q   <= 0;
            wr_tail_q   <= 0;
            rd_cnt_q    <= 0;
            rd_head_q   <= 0;
            rd_tail_q   <= 0;
            // SPI engine
            spi_state_q <= ST_IDLE;
            shift_out_q <= 8'h00;
            shift_in_q  <= 8'h00;
            bit_cnt_q   <= 0;
            clk_div_cnt_q <= 0;
            period_q    <= period_from_code({sper_q[1:0], spcr_q[1:0]});
            half_period_q <= period_q >> 1;
            block_cnt_q <= 0;
            icnt_q      <= sper_q[7:6];
        end else begin
            // Registers
            spcr_q      <= spcr_n;
            sper_q      <= sper_n;
            spif_q      <= spif_n;
            wcol_q      <= wcol_n;
            // FIFO pointers
            wr_cnt_q    <= wr_cnt_n;
            wr_head_q   <= wr_head_n;
            wr_tail_q   <= wr_tail_n;
            rd_cnt_q    <= rd_cnt_n;
            rd_head_q   <= rd_head_n;
            rd_tail_q   <= rd_tail_n;
            // Transfer block size
            icnt_q      <= sper_q[7:6];
            // SPI engine registers
            spi_state_q <= spi_state_n;
            shift_out_q <= shift_out_n;
            shift_in_q  <= shift_in_n;
            bit_cnt_q   <= bit_cnt_n;
            clk_div_cnt_q <= clk_div_cnt_n;
            period_q    <= period_from_code({sper_q[1:0], spcr_q[1:0]});
            half_period_q <= period_q >> 1;
            block_cnt_q <= block_cnt_n;
        end
    end

    // --------------------------------------------------------------------
    // SPI engine combinational next-state logic
    // --------------------------------------------------------------------
    // Helpers
    logic spe;
    logic cpol, cpha;
    logic [1:0] spr, espr;
    logic [3:0] rate_code;

    assign spe   = spcr_q[6];
    assign cpol  = spcr_q[3];
    assign cpha  = spcr_q[2];
    assign spr   = spcr_q[1:0];
    assign espr  = sper_q[1:0];
    assign rate_code = {espr, spr};

    // Default assignments
    always_comb begin
        spi_state_n   = spi_state_q;
        shift_out_n   = shift_out_q;
        shift_in_n    = shift_in_q;
        bit_cnt_n     = bit_cnt_q;
        clk_div_cnt_n = clk_div_cnt_q;
        sck_o         = cpol;                 // idle level
        mosi_o        = shift_out_q[7];        // default MSB (will be overridden)
        // FIFO updates for transfer
        wr_head_n     = wr_head_q;
        rd_tail_n     = rd_tail_q;
        rd_cnt_n      = rd_cnt_q;
        block_cnt_n   = block_cnt_q;
        spif_n        = spif_q;

        // Default: no change to flags
        // ---------------------------------
        // Disabled core handling
        if (!spe) begin
            spi_state_n   = ST_IDLE;
            sck_o         = 1'b0;  // spec: sck_o = 0 when disabled
            // clear FIFOs
            wr_cnt_n      = 0;
            wr_head_n     = 0;
            wr_tail_n     = 0;
            rd_cnt_n      = 0;
            rd_head_n     = 0;
            rd_tail_n     = 0;
            // clear SPIF and WCOL
            spif_n        = 1'b0;
            wcol_n        = 1'b0;
            // reset transfer counters
            bit_cnt_n     = 0;
            clk_div_cnt_n = 0;
            block_cnt_n   = 0;
        end else begin
            // -------------------------------------------------
            // State machine
            case (spi_state_q)
                ST_IDLE: begin
                    // sck_o rests at CPOL (already set)
                    // If FIFO not empty, start loading next byte
                    if (wr_cnt_q != 0) begin
                        // Load byte from write FIFO
                        shift_out_n = wr_fifo[wr_head_q];
                        // pop write FIFO
                        wr_head_n   = (wr_head_q + 1'b1) % WR_FIFO_DEPTH;
                        wr_cnt_n    = wr_cnt_q - 1'b1;
                        // Prepare first MOSI bit (MSB) before first leading edge (CPHA=0) or at leading edge (CPHA=1)
                        mosi_o      = shift_out_n[7];
                        // Init bit counter
                        bit_cnt_n   = 0;
                        // Reset div counter for first half period
                        clk_div_cnt_n = 0;
                        // move to transfer state
                        spi_state_n = ST_TRANSFER;
                    end
                end
                ST_TRANSFER: begin
                    // Clock divider
                    if (clk_div_cnt_q == period_q-1) begin
                        // End of full period, back to idle level (trailing edge)
                        clk_div_cnt_n = 0;
                        sck_o         = cpol;
                        // Sample MISO at trailing edge
                        shift_in_n    = {shift_in_q[6:0], miso_i};
                        // Advance bit counter
                        bit_cnt_n     = bit_cnt_q + 1'b1;
                        // Prepare next MOSI bit for following leading edge
                        if (bit_cnt_q < 7) begin
                            // Next bit is MSB- (bit_cnt+1)
                            mosi_o = shift_out_q[7 - (bit_cnt_q+1)];
                        end else begin
                            mosi_o = 1'b0; // doesn't matter after last bit
                        end
                        // Check if transfer completed
                        if (bit_cnt_q == 7) begin
                            // Transfer done after this trailing edge
                            // Push received byte into read FIFO (if space)
                            if (rd_cnt_q != RD_FIFO_DEPTH) begin
                                rd_fifo[rd_tail_q] = shift_in_n;
                                rd_tail_n = (rd_tail_q + 1'b1) % RD_FIFO_DEPTH;
                                rd_cnt_n  = rd_cnt_q + 1'b1;
                            end
                            // Update SPIF block counter
                            if (block_cnt_q == icnt_q) begin
                                spif_n    = 1'b1; // set SPIF
                                block_cnt_n = 0;
                            end else begin
                                block_cnt_n = block_cnt_q + 1'b1;
                            end
                            // Return to idle (may start next transfer immediately)
                            spi_state_n = ST_IDLE;
                        end
                    end else if (clk_div_cnt_q == half_period_q-1) begin
                        // Leading edge (away from CPOL)
                        clk_div_cnt_n = clk_div_cnt_q + 1'b1;
                        sck_o         = ~cpol;
                        // For CPHA=1, change MOSI on leading edge
                        if (cpha) begin
                            // MOSI already set above based on bit_cnt
                            // No extra action needed
                        end
                    end else begin
                        // Middle of half period
                        clk_div_cnt_n = clk_div_cnt_q + 1'b1;
                        // sck_o remains at current level (set above)
                    end
                end
                default: spi_state_n = ST_IDLE;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output (may be delayed by one cycle)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif_q && spcr_q[7];
        end
    end

    // --------------------------------------------------------------------
    // Write FIFO actual storage (synchronous write)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i) begin
        if (wr_fifo_push) begin
            wr_fifo[wr_tail_q] <= wr_fifo_wdata;
        end
    end

    // --------------------------------------------------------------------
    // Read FIFO pop handling (synchronous)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i) begin
        if (rd_fifo_pop) begin
            rd_head_q <= (rd_head_q + 1'b1) % RD_FIFO_DEPTH;
            rd_cnt_q  <= rd_cnt_q - 1'b1;
        end
    end

    // --------------------------------------------------------------------
    // Output data register (registered to meet timing)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i) begin
        dat_o <= bus_rdata;
    end

endmodule
