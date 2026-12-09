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
    // SPCR – control register (addr 0)
    logic [7:0] spcr_reg;
    // SPSR – status register (addr 1)
    logic       spif_reg;   // bit 0
    logic       wcol_reg;   // bit 1
    // SPER – extension register (addr 3)
    logic [7:0] sper_reg;
    // ------------------------------------------------------------
    // Write FIFO (4 entries)
    // ------------------------------------------------------------
    logic [7:0] wr_fifo [0:3];
    logic [1:0] wr_wr_ptr, wr_rd_ptr;
    logic [2:0] wr_cnt;      // 0..4
    // ------------------------------------------------------------
    // Read FIFO (4 entries)
    // ------------------------------------------------------------
    logic [7:0] rd_fifo [0:3];
    logic [1:0] rd_wr_ptr, rd_rd_ptr;
    logic [2:0] rd_cnt;      // 0..4
    // ------------------------------------------------------------
    // Transfer engine state
    // ------------------------------------------------------------
    typedef enum logic [1:0] { IDLE, BUSY } tx_state_t;
    tx_state_t   tx_state;
    logic [7:0] tx_shift;          // current byte being sent
    logic [7:0] rx_shift;          // receiving byte (shift register)
    logic [2:0] bit_cnt;           // 0..7
    logic [11:0] half_cnt;         // counts clk cycles for half SCK period
    // ------------------------------------------------------------
    // Misc counters
    // ------------------------------------------------------------
    logic [2:0] block_cnt;         // counts transfers within a block
    // ------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------
    // Rate code (ESPR[7:6] + SPR[1:0])
    logic [3:0] rate_code;
    // Full SCK period in clk cycles (lookup table)
    function automatic int period_from_code(input logic [3:0] code);
        case (code)
            4'b0000: period_from_code =  2;
            4'b0001: period_from_code =  4;
            4'b0010: period_from_code =  8;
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
    // ------------------------------------------------------------
    // Derived signals
    // ------------------------------------------------------------
    logic        spe;    // SPCR[SPE]
    logic        spie;   // SPCR[SPIE]
    logic        cpha;   // SPCR[CPHA]
    logic        cpol;   // SPCR[CPOL]
    logic [1:0]  spr;    // SPCR[SPR]
    logic [1:0]  espr;   // SPER[ESPR]
    logic [1:0]  icnt;   // SPER[ICNT]

    assign spe   = spcr_reg[6];
    assign spie  = spcr_reg[7];
    assign cpha  = spcr_reg[2];
    assign cpol  = spcr_reg[3];
    assign spr   = spcr_reg[1:0];
    assign espr  = sper_reg[7:6];
    assign icnt  = sper_reg[1:0];

    assign rate_code = {espr, spr};

    // ------------------------------------------------------------
    // FIFO status flags
    // ------------------------------------------------------------
    logic wffull, wfempty, rffull, rfempty;
    assign wffull = (wr_cnt == 3'd4);
    assign wfempty = (wr_cnt == 3'd0);
    assign rffull = (rd_cnt == 3'd4);
    assign rfempty = (rd_cnt == 3'd0);

    // ------------------------------------------------------------
    // Write‑collision handling
    // ------------------------------------------------------------
    logic write_collision;
    assign write_collision = we_i && (adr_i == 2'b10) && spe && wffull;

    // ------------------------------------------------------------
    // Register read data multiplexing
    // ------------------------------------------------------------
    logic [7:0] reg_rdata;
    always_comb begin
        case (adr_i)
            2'b00: reg_rdata = {spcr_reg[7:5], 1'b1, spcr_reg[3:0]}; // force MSTR=1 (bit4)
            2'b01: reg_rdata = {rfempty, rffull, wfempty, wffull, 2'b00, wcol_reg, spif_reg};
            2'b10: reg_rdata = ( !rfempty ) ? rd_fifo[rd_rd_ptr] : 8'h00;
            2'b11: reg_rdata = sper_reg;
            default: reg_rdata = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // Bus acknowledge logic (single‑cycle pulse)
    // ------------------------------------------------------------
    logic request_seen;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o        <= 1'b0;
            request_seen <= 1'b0;
        end else begin
            if (cyc_i && stb_i && !request_seen) begin
                ack_o        <= 1'b1;
                request_seen <= 1'b1;
            end else begin
                ack_o        <= 1'b0;
                if (!cyc_i || !stb_i)
                    request_seen <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Read data output (valid only when ack_o = 1)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) dat_o <= 8'h00;
        else if (ack_o) dat_o <= reg_rdata;
    end

    // ------------------------------------------------------------
    // Register write handling (performed on ack_o)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= 8'h10; // reset value
            sper_reg <= 8'h00;
            // status bits cleared
            spif_reg <= 1'b0;
            wcol_reg <= 1'b0;
        end else if (ack_o && we_i) begin
            case (adr_i)
                2'b00: spcr_reg <= dat_i;                 // SPCR
                2'b01: begin                               // SPSR – only clear bits
                    if (dat_i[7]) spif_reg <= 1'b0;        // clear SPIF
                    if (dat_i[6]) wcol_reg <= 1'b0;        // clear WCOL
                end
                2'b10: begin                               // SPDR – write to write FIFO
                    if (spe) begin
                        if (!wffull) begin
                            wr_fifo[wr_wr_ptr] <= dat_i;
                            wr_wr_ptr <= wr_wr_ptr + 2'd1;
                            wr_cnt <= wr_cnt + 3'd1;
                        end else begin
                            wcol_reg <= 1'b1; // collision
                        end
                    end
                end
                2'b11: sper_reg <= dat_i;                 // SPER
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Read from SPDR – pop read FIFO
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rd_rd_ptr <= 2'd0;
            rd_cnt    <= 3'd0;
        end else if (ack_o && !we_i && (adr_i == 2'b10)) begin
            if (!rfempty) begin
                rd_rd_ptr <= rd_rd_ptr + 2'd1;
                rd_cnt    <= rd_cnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    logic [11:0] period_full;  // full period
    logic [11:0] half_period;
    assign period_full = period_from_code(rate_code);
    assign half_period = period_full >> 1;

    // reset handling and FIFO flush when SPE = 0
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // core disabled
            tx_state    <= IDLE;
            sck_o       <= 1'b0;
            mosi_o      <= 1'b0;
            half_cnt    <= 12'd0;
            bit_cnt     <= 3'd0;
            block_cnt   <= 3'd0;
            spif_reg    <= 1'b0;
            // empty FIFOs
            wr_rd_ptr   <= 2'd0;
            wr_wr_ptr   <= 2'd0;
            wr_cnt      <= 3'd0;
            rd_rd_ptr   <= 2'd0;
            rd_wr_ptr   <= 2'd0;
            rd_cnt      <= 3'd0;
        end else begin
            // ----------------------------------------------------------------
            // Core enable/disable
            // ----------------------------------------------------------------
            if (!spe) begin
                // abort any ongoing transfer, clear state, flush FIFOs
                tx_state    <= IDLE;
                sck_o       <= cpol;
                mosi_o      <= 1'b0;
                half_cnt    <= 12'd0;
                bit_cnt     <= 3'd0;
                block_cnt   <= 3'd0;
                // Flush FIFOs
                wr_rd_ptr   <= 2'd0;
                wr_wr_ptr   <= 2'd0;
                wr_cnt      <= 3'd0;
                rd_rd_ptr   <= 2'd0;
                rd_wr_ptr   <= 2'd0;
                rd_cnt      <= 3'd0;
            end else begin
                // ----------------------------------------------------------------
                // Transfer state machine
                // ----------------------------------------------------------------
                case (tx_state)
                    IDLE: begin
                        sck_o <= cpol; // stay at idle level
                        if (wr_cnt != 3'd0) begin
                            // start a new transfer
                            tx_state   <= BUSY;
                            // load byte
                            tx_shift   <= wr_fifo[wr_rd_ptr];
                            wr_rd_ptr  <= wr_rd_ptr + 2'd1;
                            wr_cnt     <= wr_cnt - 3'd1;
                            // present first MOSI bit (bit7)
                            mosi_o     <= wr_fifo[wr_rd_ptr][7];
                            bit_cnt    <= 3'd0;
                            half_cnt   <= half_period - 12'd1; // start counting half period
                        end
                    end
                    BUSY: begin
                        if (half_cnt == 12'd0) begin
                            // toggle SCK
                            sck_o      <= ~sck_o;
                            half_cnt   <= half_period - 12'd1;
                            // Determine edge type
                            // After toggle, new level = sck_o
                            // Leading edge = sck_o != cpol
                            if (sck_o != cpol) begin // leading edge
                                if (cpha == 1'b0) begin
                                    // sample MISO
                                    rx_shift[7-bit_cnt] <= miso_i;
                                end else begin
                                    // output MOSI for this bit
                                    mosi_o <= tx_shift[7-bit_cnt];
                                end
                            end else begin // trailing edge
                                if (cpha == 1'b0) begin
                                    // output next MOSI bit (for next bit)
                                    mosi_o <= tx_shift[7-(bit_cnt+1)];
                                end else begin
                                    // sample MISO
                                    rx_shift[7-bit_cnt] <= miso_i;
                                end
                                // advance bit counter
                                if (bit_cnt == 3'd7) begin
                                    // byte transfer complete
                                    // push received byte into read FIFO (if space)
                                    if (!rffull) begin
                                        rd_fifo[rd_wr_ptr] <= rx_shift;
                                        rd_wr_ptr <= rd_wr_ptr + 2'd1;
                                        rd_cnt    <= rd_cnt + 3'd1;
                                    end
                                    // update block counter and SPIF
                                    if (icnt == 2'b00) begin
                                        // block size = 1
                                        spif_reg <= 1'b1;
                                    end else begin
                                        if (block_cnt == icnt) begin
                                            spif_reg <= 1'b1;
                                            block_cnt <= 3'd0;
                                        end else begin
                                            block_cnt <= block_cnt + 3'd1;
                                        end
                                    end
                                    // prepare for next byte or finish
                                    if (wr_cnt != 3'd0) begin
                                        // load next byte immediately
                                        tx_shift <= wr_fifo[wr_rd_ptr];
                                        wr_rd_ptr <= wr_rd_ptr + 2'd1;
                                        wr_cnt <= wr_cnt - 3'd1;
                                        mosi_o <= wr_fifo[wr_rd_ptr][7];
                                        bit_cnt <= 3'd0;
                                        // sck_o currently at CPOL (trailing edge just occurred)
                                    end else begin
                                        // no more data – go idle
                                        tx_state <= IDLE;
                                        sck_o    <= cpol;
                                    end
                                end else begin
                                    bit_cnt <= bit_cnt + 3'd1;
                                end
                            end
                        end else begin
                            half_cnt <= half_cnt - 12'd1;
                        end
                    end
                    default: tx_state <= IDLE;
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Interrupt generation
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else       inta_o <= spif_reg && spie;
    end

    // ------------------------------------------------------------
    // SCK idle level when core disabled (ensure CPOL is reflected)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) sck_o <= 1'b0;
        else if (!spe) sck_o <= cpol;
    end

endmodule
