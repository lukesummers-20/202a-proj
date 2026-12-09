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
    //======================================================================
    // Register definitions
    //======================================================================
    typedef struct packed {
        logic spiE;   // bit7
        logic spE;    // bit6
        logic rsv5;   // bit5 (reserved)
        logic MSTR;  // bit4 (always reads 1)
        logic cpol;  // bit3
        logic cpha;  // bit2
        logic [1:0] spr; // bits1:0
    } spcr_t;

    spcr_t spcr_reg, spcr_next;
    assign spcr_reg.MSTR = 1'b1; // always read‑back as 1

    typedef struct packed {
        logic [1:0] icnt;   // bits7:6
        logic [3:0] rsv;   // bits5:2 (reserved)
        logic [1:0] espr;  // bits1:0
    } sper_t;

    sper_t sper_reg, sper_next;

    // Status register bits (read‑only except clearing bits)
    logic spif;   // bit7
    logic wcol;   // bit6

    //======================================================================
    // FIFO definitions (4‑entry depth)
    //======================================================================
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W = 2; // log2(4)=2

    // Write FIFO
    logic [7:0] wr_fifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] wr_wr_ptr, wr_rd_ptr;
    logic [FIFO_PTR_W-1:0] wr_cnt; // 0..4

    // Read FIFO
    logic [7:0] rd_fifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] rd_wr_ptr, rd_rd_ptr;
    logic [FIFO_PTR_W-1:0] rd_cnt; // 0..4

    //======================================================================
    // Bus interface (ack, read data)
    //======================================================================
    logic ack_reg;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_reg <= 1'b0;
        end else begin
            // generate a single‑cycle acknowledge when a new request appears
            if (cyc_i && stb_i && !ack_reg)
                ack_reg <= 1'b1;
            else
                ack_reg <= 1'b0;
        end
    end
    assign ack_o = ack_reg;

    // Capture bus operation on the ack cycle
    // -----------------------------------------------------------------
    // Write handling
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= '{spiE:1'b0, spE:1'b0, rsv5:1'b0,
                         MSTR:1'b1, cpol:1'b0, cpha:1'b0, spr:2'b00};
            sper_reg <= '{icnt:2'b00, rsv:4'b0000, espr:2'b00};
            spif     <= 1'b0;
            wcol     <= 1'b0;
            // FIFO resets
            wr_wr_ptr <= '0; wr_rd_ptr <= '0; wr_cnt <= '0;
            rd_wr_ptr <= '0; rd_rd_ptr <= '0; rd_cnt <= '0;
        end else begin
            // default keep registers unchanged
            spcr_reg <= spcr_reg;
            sper_reg <= sper_reg;
            spif     <= spif;
            wcol     <= wcol;

            // --------- register writes ----------
            if (ack_reg && we_i) begin
                case (adr_i)
                    2'd0: begin // SPCR
                        spcr_reg.spiE <= dat_i[7];
                        spcr_reg.spE  <= dat_i[6];
                        spcr_reg.rsv5 <= dat_i[5];
                        // MSTR is forced to 1 on read, ignored on write
                        spcr_reg.cpol <= dat_i[3];
                        spcr_reg.cpha <= dat_i[2];
                        spcr_reg.spr  <= dat_i[1:0];
                    end
                    2'd1: begin // SPSR – clear flags when corresponding bit =1
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin // SPDR – write to write FIFO
                        if (wr_cnt == FIFO_DEPTH) begin
                            wcol <= 1'b1; // overflow, set WCOL
                        end else begin
                            wr_fifo_mem[wr_wr_ptr] <= dat_i;
                            wr_wr_ptr <= wr_wr_ptr + 1'b1;
                            wr_cnt <= wr_cnt + 1'b1;
                        end
                    end
                    2'd3: begin // SPER
                        sper_reg.icnt <= dat_i[7:6];
                        sper_reg.rsv  <= dat_i[5:2];
                        sper_reg.espr <= dat_i[1:0];
                    end
                    default: ;
                endcase
            end
        end
    end

    // --------- register reads ----------
    always_comb begin
        dat_o = 8'h00;
        if (ack_reg && !we_i) begin
            case (adr_i)
                2'd0: begin // SPCR – MSTR forced high on read
                    dat_o = {spcr_reg.spiE, spcr_reg.spE, spcr_reg.rsv5,
                             1'b1, spcr_reg.cpol, spcr_reg.cpha,
                             spcr_reg.spr};
                end
                2'd1: begin // SPSR
                    dat_o = {spif, wcol,
                             2'b00,
                             (wr_cnt == FIFO_DEPTH), // WFFULL
                             (wr_cnt == 0),           // WFEMPTY
                             (rd_cnt == FIFO_DEPTH), // RFFULL
                             (rd_cnt == 0)};          // RFEMPTY
                end
                2'd2: begin // SPDR – read from read FIFO (pop)
                    if (rd_cnt != 0) begin
                        dat_o = rd_fifo_mem[rd_rd_ptr];
                    end else begin
                        dat_o = 8'h00;
                    end
                end
                2'd3: begin // SPER
                    dat_o = {sper_reg.icnt, sper_reg.rsv, sper_reg.espr};
                end
                default: dat_o = 8'h00;
            endcase
        end
    end

    // Pop from read FIFO on a successful read (host reads SPDR)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // already cleared above
        end else begin
            if (ack_reg && !we_i && adr_i == 2'd2) begin // SPDR read
                if (rd_cnt != 0) begin
                    rd_rd_ptr <= rd_rd_ptr + 1'b1;
                    rd_cnt    <= rd_cnt - 1'b1;
                end
            end
        end
    end

    //======================================================================
    // SPI clock divider – builds the SCK period from rate code
    //======================================================================
    // rate_code = {ESPR[1:0], SPR[1:0]}
    function automatic int get_period_cycles(logic [3:0] rate);
        case (rate)
            4'd0 : get_period_cycles = 2;
            4'd1 : get_period_cycles = 4;
            4'd2 : get_period_cycles = 8;
            4'd3 : get_period_cycles = 32;
            4'd4 : get_period_cycles = 64;
            4'd5 : get_period_cycles = 16;
            4'd6 : get_period_cycles = 128;
            4'd7 : get_period_cycles = 256;
            4'd8 : get_period_cycles = 512;
            4'd9 : get_period_cycles = 1024;
            4'd10: get_period_cycles = 2048;
            4'd11: get_period_cycles = 4096;
            default: get_period_cycles = 2; // unused codes
        endcase
    endfunction

    logic [11:0] period_cnt;        // enough bits for max 4096
    logic [11:0] half_period;       // period/2
    logic [3:0]  rate_code;
    always_comb begin
        rate_code = {sper_reg.espr, spcr_reg.spr};
        half_period = get_period_cycles(rate_code) >> 1; // integer division
    end

    //======================================================================
    // SPI Transfer state machine
    //======================================================================
    typedef enum logic [2:0] {
        IDLE,
        LOAD,
        TRANSFER,
        DONE
    } spi_state_t;

    spi_state_t state, next_state;

    // Shift registers
    logic [7:0] shift_tx;
    logic [7:0] shift_rx;
    logic [3:0] bit_cnt; // 0..8

    // Transfer counters for SPIF (ICNT+1 transfers per block)
    logic [2:0] block_cnt; // enough for up to 4 (ICNT 2 bits)

    // -----------------------------------------------------------------
    // State transition logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state      <= IDLE;
            period_cnt <= 0;
            sck_o      <= 1'b0; // idle low when disabled
            bit_cnt    <= 0;
            shift_tx   <= 8'h00;
            shift_rx   <= 8'h00;
            block_cnt  <= 0;
        end else begin
            // default sck polarity when core disabled
            if (!spcr_reg.spE) begin
                state      <= IDLE;
                sck_o      <= 1'b0;
                period_cnt <= 0;
            end else begin
                state <= next_state;

                // clock divider tick
                if (period_cnt == half_period-1) begin
                    period_cnt <= 0;
                    sck_o <= ~sck_o; // toggle each half period
                end else begin
                    period_cnt <= period_cnt + 1'b1;
                end

                // Transfer actions
                case (state)
                    IDLE: begin
                        sck_o <= spcr_reg.cpol; // idle at CPOL
                    end
                    LOAD: begin
                        // load next byte from write FIFO
                        shift_tx <= wr_fifo_mem[wr_rd_ptr];
                        // prepare receive shift register
                        shift_rx <= 8'h00;
                        // update write FIFO pointers
                        wr_rd_ptr <= wr_rd_ptr + 1'b1;
                        wr_cnt    <= wr_cnt - 1'b1;
                        bit_cnt   <= 4'd0;
                    end
                    TRANSFER: begin
                        // Handle MOSI output according to CPHA
                        // Output changes on trailing edge when CPHA=0,
                        // on leading edge when CPHA=1.
                        // We evaluate on each SCK toggle.
                        if (sck_o != spcr_reg.cpol) begin // leading edge
                            if (spcr_reg.cpha) begin
                                // CPHA=1: change MOSI now
                                mosi_o <= shift_tx[7];
                            end
                        end else begin // trailing edge
                            if (!spcr_reg.cpha) begin
                                // CPHA=0: change MOSI now
                                mosi_o <= shift_tx[7];
                            end
                        end

                        // Capture MISO at appropriate edge
                        if (sck_o != spcr_reg.cpol) begin // leading edge
                            // capture on leading edge when CPHA=0
                            if (!spcr_reg.cpha) begin
                                shift_rx[7-bit_cnt] <= miso_i;
                            end
                        end else begin // trailing edge
                            // capture on trailing edge when CPHA=1
                            if (spcr_reg.cpha) begin
                                shift_rx[7-bit_cnt] <= miso_i;
                            end
                        end

                        // Shift TX after the edge where MOSI was presented
                        if ((sck_o != spcr_reg.cpol && !spcr_reg.cpha) ||
                            (sck_o == spcr_reg.cpol &&  spcr_reg.cpha)) begin
                            // after MOSI was stable for a half‑cycle, shift
                            shift_tx <= {shift_tx[6:0], 1'b0};
                            bit_cnt <= bit_cnt + 1'b1;
                            if (bit_cnt == 4'd7) begin
                                // last bit transferred
                                // push received byte into read FIFO
                                if (rd_cnt != FIFO_DEPTH) begin
                                    rd_fifo_mem[rd_wr_ptr] <= shift_rx;
                                    rd_wr_ptr <= rd_wr_ptr + 1'b1;
                                    rd_cnt    <= rd_cnt + 1'b1;
                                end
                                // block counter update for SPIF
                                if (block_cnt == sper_reg.icnt) begin
                                    spif <= 1'b1; // block complete
                                    block_cnt <= 0;
                                end else begin
                                    block_cnt <= block_cnt + 1'b1;
                                end
                            end
                        end
                    end
                    DONE: begin
                        // nothing
                    end
                endcase
            end
        end
    end

    // -----------------------------------------------------------------
    // Next state logic
    // -----------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (spcr_reg.spE && (wr_cnt != 0))
                    next_state = LOAD;
            end
            LOAD: begin
                next_state = TRANSFER;
            end
            TRANSFER: begin
                if (bit_cnt == 4'd8) // after 8 bits (16 half‑periods)
                    next_state = DONE;
            end
            DONE: begin
                if (wr_cnt != 0)
                    next_state = LOAD;
                else
                    next_state = IDLE;
            end
        endcase
    end

    //======================================================================
    // Interrupt generation
    //======================================================================
    assign inta_o = spif && spcr_reg.spiE;

    //======================================================================
    // Ensure sck_o idle level when core disabled
    //======================================================================
    // Already forced to 0 when !spE above

endmodule
