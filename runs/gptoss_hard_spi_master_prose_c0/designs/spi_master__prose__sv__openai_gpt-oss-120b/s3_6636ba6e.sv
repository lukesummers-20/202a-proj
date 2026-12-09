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
    logic [7:0] spcr_reg;   // SPCR
    logic [7:0] sper_reg;   // SPER
    logic        spif;      // SPI interrupt flag
    logic        wcol;      // Write collision flag

    // --------------------------------------------------------------------
    // FIFO definitions (4‑entry each)
    // --------------------------------------------------------------------
    logic [7:0] wr_fifo [0:3];
    logic [1:0] wr_head;   // write pointer (next free)
    logic [1:0] wr_tail;   // read pointer (oldest)
    logic [2:0] wr_cnt;    // number of entries (0‑4)

    logic [7:0] rd_fifo [0:3];
    logic [1:0] rd_head;   // write pointer (next free)
    logic [1:0] rd_tail;   // read pointer (oldest)
    logic [2:0] rd_cnt;    // number of entries (0‑4)

    // --------------------------------------------------------------------
    // Transfer control
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_LOAD, ST_RUN} state_t;
    state_t          cur_st, nxt_st;

    logic [7:0]      shift_out;   // transmit shift register
    logic [7:0]      shift_in;    // receive shift register
    logic [3:0]      bit_cnt;     // counts bits left (0‑8)
    logic [11:0]     div_cnt;     // clock‑divider counter (max 4096)
    logic [11:0]     half_period; // half period in clk_i cycles
    logic            sck_reg;     // internal sck value
    logic            edge_lead;   // 1 = leading edge, 0 = trailing
    logic            spe;         // core enable (SPCR[6])
    logic            cpol;        // CPOL (SPCR[3])
    logic            cpha;        // CPHA (SPCR[2])
    logic [3:0]      rate_code;   // {ESPR[7:6], SPR[1:0]}
    logic [1:0]      icnt;        // ICNT (SPER[7:6])
    logic [2:0]      block_cnt;   // transfers within current block

    // --------------------------------------------------------------------
    // Function: period (full) in clk_i cycles for a given 4‑bit code
    // --------------------------------------------------------------------
    function automatic logic [11:0] period_cycles (input logic [3:0] code);
        case (code)
            4'd0 : period_cycles = 12'd2;
            4'd1 : period_cycles = 12'd4;
            4'd2 : period_cycles = 12'd8;
            4'd3 : period_cycles = 12'd32;
            4'd4 : period_cycles = 12'd64;
            4'd5 : period_cycles = 12'd16;
            4'd6 : period_cycles = 12'd128;
            4'd7 : period_cycles = 12'd256;
            4'd8 : period_cycles = 12'd512;
            4'd9 : period_cycles = 12'd1024;
            4'd10: period_cycles = 12'd2048;
            4'd11: period_cycles = 12'd4096;
            default: period_cycles = 12'd2; // never used codes
        endcase
    endfunction

    // --------------------------------------------------------------------
    // Bus acknowledge & read data
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= (cyc_i && stb_i) ? 1'b1 : 1'b0;
        end
    end

    // --------------------------------------------------------------------
    // Register write handling (synchronous on ack)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= 8'h10;
            sper_reg <= 8'h00;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            // FIFO reset
            wr_head  <= 2'd0;
            wr_tail  <= 2'd0;
            wr_cnt   <= 3'd0;
            rd_head  <= 2'd0;
            rd_tail  <= 2'd0;
            rd_cnt   <= 3'd0;
        end else if (ack_o && cyc_i && stb_i && we_i) begin
            unique case (adr_i)
                2'd0: begin
                    spcr_reg <= dat_i;
                end
                2'd1: begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                2'd2: begin
                    if (spe) begin
                        if (wr_cnt < 4) begin
                            wr_fifo[wr_head] <= dat_i;
                            wr_head <= wr_head + 2'd1;
                            wr_cnt  <= wr_cnt + 3'd1;
                        end else begin
                            wcol <= 1'b1; // write collision
                        end
                    end
                end
                2'd3: begin
                    sper_reg <= dat_i;
                end
                default: ;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Read data multiplexing (combinational)
    // --------------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        if (cyc_i && stb_i && !we_i) begin
            unique case (adr_i)
                2'd0: begin
                    // MSTR bit forced to 1
                    dat_o = {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                end
                2'd1: begin
                    dat_o = {
                        spif,
                        wcol,
                        2'b00,
                        (wr_cnt == 4) ? 1'b1 : 1'b0, // WFFULL
                        (wr_cnt == 0) ? 1'b1 : 1'b0, // WFEMPTY
                        (rd_cnt == 4) ? 1'b1 : 1'b0, // RFFULL
                        (rd_cnt == 0) ? 1'b1 : 1'b0  // RFEMPTY
                    };
                end
                2'd2: begin
                    if (rd_cnt != 0) begin
                        dat_o = rd_fifo[rd_tail];
                    end else begin
                        dat_o = 8'h00;
                    end
                end
                2'd3: begin
                    dat_o = sper_reg;
                end
                default: dat_o = 8'h00;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // FIFO pop on read of SPDR (synchronous on ack)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rd_head <= 2'd0;
            rd_tail <= 2'd0;
            rd_cnt  <= 3'd0;
        end else if (ack_o && cyc_i && stb_i && !we_i && adr_i == 2'd2) begin
            if (rd_cnt != 0) begin
                rd_tail <= rd_tail + 2'd1;
                rd_cnt  <= rd_cnt - 3'd1;
            end
        end
    end

    // --------------------------------------------------------------------
    // Core enable, mode bits, and rate code extraction
    // --------------------------------------------------------------------
    assign spe        = spcr_reg[6];
    assign cpol       = spcr_reg[3];
    assign cpha       = spcr_reg[2];
    assign rate_code  = {sper_reg[7:6], spcr_reg[1:0]};
    assign icnt       = sper_reg[7:6];

    // --------------------------------------------------------------------
    // Transfer state machine
    // --------------------------------------------------------------------
    // Compute half period (minimum 1)
    always_comb begin
        logic [11:0] full;
        full = period_cycles(rate_code);
        half_period = (full >> 1);
        if (half_period == 0) half_period = 12'd1;
    end

    // State transition
    always_comb begin
        nxt_st = cur_st;
        case (cur_st)
            ST_IDLE: begin
                if (spe && (wr_cnt != 0)) nxt_st = ST_LOAD;
            end
            ST_LOAD: begin
                nxt_st = ST_RUN;
            end
            ST_RUN: begin
                if ((bit_cnt == 0) && (div_cnt == 0)) nxt_st = ST_IDLE;
            end
            default: nxt_st = ST_IDLE;
        endcase
    end

    // State register
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) cur_st <= ST_IDLE;
        else if (ack_o && cyc_i && stb_i && we_i && adr_i == 2'd0) begin
            // No state change during write to control register (already captured above)
            cur_st <= cur_st;
        end else begin
            cur_st <= nxt_st;
        end
    end

    // Transfer operation
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // reset all transfer related signals
            shift_out    <= 8'h00;
            shift_in     <= 8'h00;
            bit_cnt      <= 4'd0;
            div_cnt      <= 12'd0;
            sck_reg      <= 1'b0;
            mosi_o       <= 1'b0;
            sck_o        <= 1'b0;
            block_cnt    <= 3'd0;
            spif         <= 1'b0;
        end else begin
            // default SCK when disabled
            if (!spe) begin
                sck_reg <= 1'b0;
                sck_o   <= 1'b0;
                // clear FIFO and flags per spec
                wr_head <= 2'd0;
                wr_tail <= 2'd0;
                wr_cnt  <= 3'd0;
                rd_head <= 2'd0;
                rd_tail <= 2'd0;
                rd_cnt  <= 3'd0;
                spif    <= 1'b0;
                wcol    <= 1'b0;
                // keep idle state
                cur_st  <= ST_IDLE;
            end else begin
                case (cur_st)
                    ST_IDLE: begin
                        sck_reg <= cpol; // idle SCK = CPOL
                        sck_o   <= cpol;
                    end
                    ST_LOAD: begin
                        // take byte from write FIFO
                        shift_out <= wr_fifo[wr_tail];
                        wr_tail   <= wr_tail + 2'd1;
                        wr_cnt    <= wr_cnt - 3'd1;
                        // prepare for first bit
                        bit_cnt   <= 4'd8;
                        // set MOSI for first bit according to CPHA
                        if (!cpha) mosi_o <= wr_fifo[wr_tail][7];
                        // start divider
                        div_cnt   <= half_period - 1;
                        // SCK starts at CPOL
                        sck_reg   <= cpol;
                        sck_o     <= cpol;
                    end
                    ST_RUN: begin
                        if (div_cnt != 0) begin
                            div_cnt <= div_cnt - 12'd1;
                        end else begin
                            // toggle SCK
                            sck_reg <= ~sck_reg;
                            sck_o   <= ~sck_reg;
                            // determine edge type
                            edge_lead = (sck_reg != cpol);
                            // Leading edge actions
                            if (edge_lead) begin
                                if (cpha) begin
                                    // CPHA=1 : output MOSI on leading edge
                                    mosi_o <= shift_out[7];
                                end else begin
                                    // CPHA=0 : sample MISO on leading edge
                                    shift_in <= {shift_in[6:0], miso_i};
                                end
                            end else begin
                                // Trailing edge actions
                                if (cpha) begin
                                    // CPHA=1 : sample MISO on trailing edge
                                    shift_in <= {shift_in[6:0], miso_i};
                                end else begin
                                    // CPHA=0 : output MOSI on trailing edge
                                    mosi_o <= shift_out[7];
                                end
                                // After trailing edge, shift registers and count bits
                                shift_out <= {shift_out[6:0], 1'b0};
                                bit_cnt   <= bit_cnt - 4'd1;
                            end
                            // reload divider
                            div_cnt <= half_period - 1;
                        end

                        // Transfer complete?
                        if ((bit_cnt == 0) && (div_cnt == 0) && sck_reg == cpol) begin
                            // push received byte into read FIFO (if space)
                            if (rd_cnt < 4) begin
                                rd_fifo[rd_head] <= shift_in;
                                rd_head <= rd_head + 2'd1;
                                rd_cnt  <= rd_cnt + 3'd1;
                            end
                            // Block counter for SPIF
                            if (block_cnt == icnt) begin
                                spif      <= 1'b1;
                                block_cnt <= 3'd0;
                            end else begin
                                block_cnt <= block_cnt + 3'd1;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output (one‑cycle latency acceptable per spec)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else inta_o <= (spif && spcr_reg[7]) ? 1'b1 : 1'b0;
    end

endmodule
