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
    // SPCR (addr 0)
    logic [7:0] spcr_reg;
    // SPSR (addr 1)
    logic [7:0] spsr_reg;
    // SPER (addr 3)
    logic [7:0] sper_reg;
    // ------------------------------------------------------------
    // FIFO definitions (4‑deep)
    // ------------------------------------------------------------
    logic [7:0] wr_fifo_mem [0:3];
    logic [1:0] wr_wr_ptr, wr_rd_ptr;
    logic [2:0] wr_cnt;          // 0‑4

    logic [7:0] rd_fifo_mem [0:3];
    logic [1:0] rd_wr_ptr, rd_rd_ptr;
    logic [2:0] rd_cnt;          // 0‑4

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic {IDLE, ACTIVE} state_t;
    state_t               trans_state;
    logic [7:0]           shift_out_reg;
    logic [7:0]           shift_in_reg;
    logic [2:0]           bit_cnt;          // 0‑8 (8 means finished)
    logic [31:0]          half_cnt;         // counts down to 0, then toggle SCK
    logic                 spe, spi_e, cpha, cpol;
    logic [1:0]           spr, esper;
    logic [3:0]           rate_code;
    logic [31:0]          period;           // full SCK period in clk_i cycles
    logic [31:0]          half_period;      // half of period
    logic [1:0]           icnt;             // block size = icnt+1
    logic [2:0]           blk_cnt;          // transfers done in current block

    // ------------------------------------------------------------
    // Rate‑code lookup table (full period in clk_i cycles)
    // ------------------------------------------------------------
    function automatic logic [31:0] period_for_code(input logic [3:0] code);
        case (code)
            4'd0 : period_for_code =  2;
            4'd1 : period_for_code =  4;
            4'd2 : period_for_code =  8;
            4'd3 : period_for_code = 32;
            4'd4 : period_for_code = 64;
            4'd5 : period_for_code = 16;
            4'd6 : period_for_code =128;
            4'd7 : period_for_code =256;
            4'd8 : period_for_code =512;
            4'd9 : period_for_code =1024;
            4'd10: period_for_code =2048;
            4'd11: period_for_code =4096;
            default: period_for_code = 2; // never used codes map to minimal period
        endcase
    endfunction

    // ------------------------------------------------------------
    // Bus request detection
    // ------------------------------------------------------------
    logic request;
    assign request = cyc_i && stb_i;

    // ------------------------------------------------------------
    // Asynchronous reset handling (active‑low)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // ---- registers ----
            spcr_reg   <= 8'h10;           // reset value
            spsr_reg   <= 8'h05;           // reset value (RFEMPTY=1, WFEMPTY=1, SPIF=1)
            sper_reg   <= 8'h00;

            // ---- FIFO ----
            wr_wr_ptr  <= 2'd0;
            wr_rd_ptr  <= 2'd0;
            wr_cnt     <= 3'd0;
            rd_wr_ptr  <= 2'd0;
            rd_rd_ptr  <= 2'd0;
            rd_cnt     <= 3'd0;

            // ---- transfer engine ----
            trans_state  <= IDLE;
            sck_o        <= 1'b0;
            mosi_o       <= 1'b0;
            shift_out_reg<= 8'd0;
            shift_in_reg <= 8'd0;
            bit_cnt      <= 3'd0;
            half_cnt     <= 0;
            blk_cnt      <= 3'd0;

            // ---- status ----
            ack_o   <= 1'b0;
        end else begin
            // ----------------------------------------------------
            // Bus handling (read/write, ack)
            // ----------------------------------------------------
            // one‑cycle acknowledge
            ack_o <= request && !ack_o;

            // write handling (takes effect exactly on the cycle where ack_o becomes 1)
            if (request && we_i) begin
                case (adr_i)
                    2'b00: begin                       // SPCR
                        // MSTR (bit4) is read‑only; ignore writes to it
                        spcr_reg[7:5] <= dat_i[7:5]; // SPIE, SPE, reserved
                        spcr_reg[3:0] <= dat_i[3:0]; // CPOL, CPHA, SPR
                    end
                    2'b01: begin                       // SPSR
                        // Bit7 clears SPIF, Bit6 clears WCOL
                        if (dat_i[7]) spsr_reg[7] <= 1'b0;   // clear SPIF
                        if (dat_i[6]) spsr_reg[6] <= 1'b0;   // clear WCOL
                        // other bits are ignored
                    end
                    2'b10: begin                       // SPDR (write)
                        if (wr_cnt < 4) begin
                            wr_fifo_mem[wr_wr_ptr] <= dat_i;
                            wr_wr_ptr <= wr_wr_ptr + 1'b1;
                            wr_cnt    <= wr_cnt + 1'b1;
                        end else begin
                            // write collision
                            spsr_reg[6] <= 1'b1; // set WCOL
                        end
                    end
                    2'b11: begin                       // SPER
                        sper_reg <= dat_i;
                    end
                endcase
            end

            // ----------------------------------------------------
            // Read data multiplexing (valid only when ack_o = 1)
            // ----------------------------------------------------
            if (request && !we_i) begin
                case (adr_i)
                    2'b00: begin   // SPCR (MSTR forced to 1)
                        dat_o <= {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                    end
                    2'b01: begin   // SPSR (bits4‑5 are always zero)
                        dat_o <= spsr_reg;
                    end
                    2'b10: begin   // SPDR (read from read FIFO)
                        if (rd_cnt != 0) begin
                            dat_o <= rd_fifo_mem[rd_rd_ptr];
                            // pop the read FIFO
                            rd_rd_ptr <= rd_rd_ptr + 1'b1;
                            rd_cnt    <= rd_cnt - 1'b1;
                        end else begin
                            dat_o <= 8'd0;
                        end
                    end
                    2'b11: begin   // SPER
                        dat_o <= sper_reg;
                    end
                endcase
            end else begin
                dat_o <= 8'd0;
            end

            // ----------------------------------------------------
            // Extract control bits
            // ----------------------------------------------------
            spe   = spcr_reg[6];
            spi_e = spcr_reg[7];
            cpha  = spcr_reg[2];
            cpol  = spcr_reg[3];
            spr   = spcr_reg[1:0];
            esper = sper_reg[1:0];
            icnt  = sper_reg[7:6];
            rate_code = {esper, spr};

            // ----------------------------------------------------
            // Compute SCK period (full) and half period
            // ----------------------------------------------------
            period      = period_for_code(rate_code);
            half_period = period >> 1; // always integer

            // ----------------------------------------------------
            // FIFO status flags update (SPSR bits 0‑3)
            // ----------------------------------------------------
            spsr_reg[0] <= (rd_cnt == 0);   // RFEMPTY
            spsr_reg[1] <= (rd_cnt == 4);   // RFFULL
            spsr_reg[2] <= (wr_cnt == 0);   // WFEMPTY
            spsr_reg[3] <= (wr_cnt == 4);   // WFFULL
            // bits 4‑5 are always zero (implicitly)

            // ----------------------------------------------------
            // Interrupt output
            // ----------------------------------------------------
            inta_o <= spi_e && spsr_reg[7]; // SPIF & SPIE

            // ----------------------------------------------------
            // Transfer engine
            // ----------------------------------------------------
            // Abort and clear when SPE is de‑asserted
            if (!spe) begin
                trans_state   <= IDLE;
                sck_o         <= 1'b0;          // forced low while disabled
                mosi_o        <= 1'b0;
                // clear FIFOs and flags
                wr_wr_ptr     <= 2'd0;
                wr_rd_ptr     <= 2'd0;
                wr_cnt        <= 3'd0;
                rd_wr_ptr     <= 2'd0;
                rd_rd_ptr     <= 2'd0;
                rd_cnt        <= 3'd0;
                spsr_reg[6]  <= 1'b0;          // WCOL
                spsr_reg[7]  <= 1'b0;          // SPIF
                blk_cnt       <= 3'd0;
            end else begin
                // Normal operation when SPE = 1
                // Ensure SCK idle level is CPOL when nothing is transferring
                if (trans_state == IDLE) begin
                    sck_o <= cpol;
                end

                // Start a new transfer if idle and write FIFO not empty
                if (trans_state == IDLE && wr_cnt != 0) begin
                    // dequeue one byte
                    shift_out_reg <= wr_fifo_mem[wr_rd_ptr];
                    wr_rd_ptr    <= wr_rd_ptr + 1'b1;
                    wr_cnt       <= wr_cnt - 1'b1;

                    // initialise counters
                    bit_cnt      <= 3'd0;
                    half_cnt     <= (half_period == 0) ? 0 : half_period - 1;
                    trans_state  <= ACTIVE;

                    // MOSI initial value for CPHA=0 (data is presented before first leading edge)
                    if (!cpha) mosi_o <= wr_fifo_mem[wr_rd_ptr][7];
                end

                // Active transfer handling
                if (trans_state == ACTIVE) begin
                    // count half‑period cycles
                    if (half_cnt == 0) begin
                        // toggle SCK
                        sck_o <= ~sck_o;

                        // Determine edge type
                        // after toggle, new SCK level is sck_o (already updated)
                        // leading edge = transition *away* from CPOL => new SCK != CPOL
                        // trailing edge = new SCK == CPOL
                        if (sck_o != cpol) begin    // leading edge
                            if (!cpha) begin
                                // sample MISO (CPHA=0 samples on leading)
                                shift_in_reg[7-bit_cnt] <= miso_i;
                            end else begin
                                // present MOSI (CPHA=1 changes on leading)
                                mosi_o <= shift_out_reg[7-bit_cnt];
                            end
                        end else begin                // trailing edge
                            if (cpha) begin
                                // sample MISO (CPHA=1 samples on trailing)
                                shift_in_reg[7-bit_cnt] <= miso_i;
                            end else begin
                                // change MOSI for next bit (CPHA=0 changes on trailing)
                                if (bit_cnt < 7) begin
                                    mosi_o <= shift_out_reg[7-(bit_cnt+1)];
                                end
                            end
                            // advance bit counter after trailing edge
                            bit_cnt <= bit_cnt + 1'b1;
                        end

                        // reload half‑period counter
                        half_cnt <= (half_period == 0) ? 0 : half_period - 1;
                    end else begin
                        half_cnt <= half_cnt - 1'b1;
                    end

                    // Transfer complete after the trailing edge of bit 7 (bit_cnt becomes 8)
                    if (bit_cnt == 8) begin
                        // push received byte into read FIFO (if space)
                        if (rd_cnt < 4) begin
                            rd_fifo_mem[rd_wr_ptr] <= shift_in_reg;
                            rd_wr_ptr <= rd_wr_ptr + 1'b1;
                            rd_cnt    <= rd_cnt + 1'b1;
                        end
                        // block counter handling for SPIF
                        blk_cnt <= blk_cnt + 1'b1;
                        if (blk_cnt + 1'b1 == icnt + 1'b1) begin
                            spsr_reg[7] <= 1'b1; // set SPIF
                            blk_cnt <= 3'd0;
                        end
                        // return to idle state
                        trans_state <= IDLE;
                        // bring SCK back to idle level
                        sck_o <= cpol;
                        // MOSI idle low
                        mosi_o <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
