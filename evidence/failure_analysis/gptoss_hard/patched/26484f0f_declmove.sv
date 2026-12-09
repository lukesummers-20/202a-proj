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
    // SPCR (address 0)
    logic        spe;          // SPI Enable
    logic        spie;         // Interrupt Enable
    logic        cpol;         // Clock polarity
    logic        cpha;         // Clock phase
    logic [1:0]  spr;          // Rate code LSBs
    logic        spcr_reserved;
    // SPER (address 3)
    logic [1:0]  espr;         // Rate code MSBs
    logic [3:0]   sper_reserved;
    logic [1:0]   icnt;         // Interrupt block size = icnt+1
    // SPSR (address 1)
    logic        spif;         // Transfer complete flag
    logic        wcol;         // Write collision flag
    // Write FIFO (depth 4)
    logic [7:0]   wf_mem [0:3];
    logic [1:0]   wf_wr_ptr, wf_rd_ptr;
    logic [2:0]   wf_cnt;        // 0‑4
    // Read FIFO (depth 4)
    logic [7:0]   rf_mem [0:3];
    logic [1:0]   rf_wr_ptr, rf_rd_ptr;
    logic [2:0]   rf_cnt;        // 0‑4
    // Transfer engine
    typedef enum logic [1:0] {ST_IDLE, ST_ACTIVE, ST_DONE} tr_state_t;
    tr_state_t    tr_state;
    logic [7:0]   shift_out;    // MOSI shift register
    logic [7:0]   shift_in;     // MISO shift register
    logic [3:0]   bits_left;    // counts 8..0
    logic [12:0]  sck_cnt;      // counts clk cycles for half period
    logic         sck_edge_lead; // 1 = leading edge (CPOL->!CPOL)
    // Block counter for SPIF
    logic [1:0]   blk_cnt;      // counts transfers inside a block (max 3)
    // ------------------------------------------------------------
    // Functions
    // ------------------------------------------------------------
    function automatic int period_from_code(input [3:0] code);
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
    // ------------------------------------------------------------
    // Reset / Register write handling
    // ------------------------------------------------------------
    int unsigned  period; // moved decl
    int unsigned  half_period; // moved decl
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // registers
            spe            <= 1'b0;
            spie           <= 1'b0;
            cpol           <= 1'b0;
            cpha           <= 1'b0;
            spr            <= 2'b00;
            spcr_reserved  <= 1'b0;
            espr           <= 2'b00;
            sper_reserved  <= 4'b0000;
            icnt           <= 2'b00;
            // status
            spif           <= 1'b0;
            wcol           <= 1'b0;
            // FIFOs
            wf_wr_ptr      <= 2'd0;
            wf_rd_ptr      <= 2'd0;
            wf_cnt         <= 3'd0;
            rf_wr_ptr      <= 2'd0;
            rf_rd_ptr      <= 2'd0;
            rf_cnt         <= 3'd0;
            // transfer engine
            tr_state       <= ST_IDLE;
            shift_out      <= 8'd0;
            shift_in       <= 8'd0;
            bits_left      <= 4'd0;
            sck_cnt        <= 13'd0;
            sck_o          <= 1'b0;
            mosi_o         <= 1'b0;
            // block counter
            blk_cnt        <= 2'd0;
            // bus
            ack_o          <= 1'b0;
            dat_o          <= 8'd0;
        end else begin
            // ----------------------------------------------------
            // Bus hand‑shake (Wishbone‑like)
            // ----------------------------------------------------
            ack_o <= 1'b0;
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                // write
                if (we_i) begin
                    unique case (adr_i)
                        2'b00: begin   // SPCR
                            // MSTR is forced to 1 on read, ignored on write
                            spie          <= dat_i[7];
                            spe           <= dat_i[6];
                            spcr_reserved <= dat_i[5];
                            // bit4 is MSTR (ignore)
                            cpol          <= dat_i[3];
                            cpha          <= dat_i[2];
                            spr           <= dat_i[1:0];
                        end
                        2'b01: begin   // SPSR – clear flags
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'b10: begin   // SPDR – write to write FIFO
                            if (wf_cnt == 3'd4) begin
                                wcol <= 1'b1; // collision
                            end else begin
                                wf_mem[wf_wr_ptr] <= dat_i;
                                wf_wr_ptr          <= wf_wr_ptr + 2'd1;
                                wf_cnt             <= wf_cnt + 3'd1;
                            end
                        end
                        2'b11: begin   // SPER
                            espr          <= dat_i[7:6];
                            sper_reserved <= dat_i[5:2];
                            icnt          <= dat_i[1:0];
                        end
                    endcase
                end else begin
                    // read
                    unique case (adr_i)
                        2'b00: begin   // SPCR read
                            dat_o <= {spie, spe, spcr_reserved, 1'b1, cpol, cpha, spr};
                        end
                        2'b01: begin   // SPSR read
                            // order: RFEMPTY,RFFULL,WFEMPTY,WFFULL,0,0,WCOL,SPIF
                            dat_o <= {
                                (rf_cnt == 3'd0),               // RFEMPTY
                                (rf_cnt == 3'd4),               // RFFULL
                                (wf_cnt == 3'd0),               // WFEMPTY
                                (wf_cnt == 3'd4),               // WFFULL
                                2'b00,
                                wcol,
                                spif
                            };
                        end
                        2'b10: begin   // SPDR read – pop from read FIFO
                            if (rf_cnt != 3'd0) begin
                                dat_o          <= rf_mem[rf_rd_ptr];
                                rf_rd_ptr      <= rf_rd_ptr + 2'd1;
                                rf_cnt         <= rf_cnt - 3'd1;
                            end else begin
                                dat_o          <= 8'd0;
                            end
                        end
                        2'b11: begin   // SPER read
                            dat_o <= {espr, sper_reserved, icnt};
                        end
                    endcase
                end
            end
            // ----------------------------------------------------
            // Transfer engine
            // ----------------------------------------------------
            // Compute half period
            period      = period_from_code({espr, spr});
            half_period = period >> 1; // always integer
            // Force sck_o low when SPE disabled
            if (!spe) begin
                sck_o      <= 1'b0;
                tr_state   <= ST_IDLE;
                sck_cnt    <= 13'd0;
                bits_left  <= 4'd0;
                mosi_o     <= 1'b0;
            end else begin
                case (tr_state)
                    ST_IDLE: begin
                        // start a new transfer if data available
                        if (wf_cnt != 3'd0) begin
                            // load shift register
                            shift_out    <= wf_mem[wf_rd_ptr];
                            wf_rd_ptr    <= wf_rd_ptr + 2'd1;
                            wf_cnt       <= wf_cnt - 3'd1;
                            bits_left    <= 4'd8;
                            shift_in     <= 8'd0;
                            // initialise sck to idle level
                            sck_o        <= cpol;
                            sck_cnt      <= 13'd0;
                            // MOSI according to mode
                            if (!cpha) begin
                                mosi_o   <= wf_mem[wf_rd_ptr][7];
                            end else begin
                                mosi_o   <= 1'b0;
                            end
                            tr_state     <= ST_ACTIVE;
                        end else begin
                            sck_o    <= cpol;
                            mosi_o   <= 1'b0;
                        end
                    end
                    ST_ACTIVE: begin
                        // count clk cycles and toggle sck when half period elapsed
                        if (sck_cnt == (half_period - 1)) begin
                            // Edge processing
                            logic leading_edge;
                            leading_edge = (sck_o == cpol); // before toggle
                            sck_o        <= ~sck_o;          // toggle
                            sck_cnt      <= 13'd0;
                            // Handle SPI bit timing
                            if (bits_left != 0) begin
                                if (!cpha) begin
                                    // CPHA = 0 : sample MOSI on leading, shift on trailing
                                    if (leading_edge) begin
                                        // no shift, just sample MISO
                                        shift_in <= {shift_in[6:0], miso_i};
                                    end else begin
                                        // trailing edge: shift out next bit
                                        bits_left <= bits_left - 4'd1;
                                        shift_out <= {shift_out[6:0], 1'b0};
                                        mosi_o    <= shift_out[6]; // next MSB
                                        // also sample MISO on leading already done
                                    end
                                end else begin
                                    // CPHA = 1 : shift out on leading, sample on trailing
                                    if (leading_edge) begin
                                        // output current MSB
                                        mosi_o    <= shift_out[7];
                                        // shift register for next bit
                                        shift_out <= {shift_out[6:0], 1'b0};
                                        bits_left <= bits_left - 4'd1;
                                    end else begin
                                        // trailing edge: sample MISO
                                        shift_in <= {shift_in[6:0], miso_i};
                                    end
                                end
                            end
                            // Transfer complete ?
                            if (bits_left == 0 && !cpha && leading_edge) begin
                                // For CPHA=0 the last bit is captured on leading edge of final pulse
                                // (already stored in shift_in)
                                // Push received byte
                                if (rf_cnt != 3'd4) begin
                                    rf_mem[rf_wr_ptr] <= shift_in;
                                    rf_wr_ptr         <= rf_wr_ptr + 2'd1;
                                    rf_cnt            <= rf_cnt + 3'd1;
                                end
                                // Set SPIF according to block size
                                if (blk_cnt == icnt) begin
                                    spif   <= 1'b1;
                                    blk_cnt <= 2'd0;
                                end else begin
                                    blk_cnt <= blk_cnt + 2'd1;
                                end
                                tr_state <= ST_DONE;
                            end else if (bits_left == 0 && cpha && !leading_edge) begin
                                // For CPHA=1 the last bit captured on trailing edge
                                if (rf_cnt != 3'd4) begin
                                    rf_mem[rf_wr_ptr] <= shift_in;
                                    rf_wr_ptr         <= rf_wr_ptr + 2'd1;
                                    rf_cnt            <= rf_cnt + 3'd1;
                                end
                                if (blk_cnt == icnt) begin
                                    spif   <= 1'b1;
                                    blk_cnt <= 2'd0;
                                end else begin
                                    blk_cnt <= blk_cnt + 2'd1;
                                end
                                tr_state <= ST_DONE;
                            end
                        end else begin
                            sck_cnt <= sck_cnt + 13'd1;
                        end
                    end
                    ST_DONE: begin
                        // Return sck to idle level if not already there
                        if (sck_o != cpol) begin
                            if (sck_cnt == (half_period - 1)) begin
                                sck_o   <= ~sck_o;
                                sck_cnt <= 13'd0;
                            end else begin
                                sck_cnt <= sck_cnt + 13'd1;
                            end
                        end else begin
                            // ready for next byte
                            tr_state <= ST_IDLE;
                        end
                        mosi_o <= 1'b0;
                    end
                    default: tr_state <= ST_IDLE;
                endcase
            end
            // ----------------------------------------------------
            // Interrupt output (one‑cycle delayed allowed)
            // ----------------------------------------------------
            inta_o <= spif && spie;
        end
    end

endmodule
