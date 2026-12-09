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
    // ------------------------------------------------------------
    // Register definitions
    // ------------------------------------------------------------
    // SPCR ---------------------------------------------------------
    logic [7:0] spcr_reg;
    localparam logic [7:0] SPCR_RESET = 8'h10; // 0b0001_0000

    // SPER ---------------------------------------------------------
    logic [7:0] sper_reg;
    localparam logic [7:0] SPER_RESET = 8'h00;

    // Status flags -------------------------------------------------
    logic       spif;        // interrupt flag
    logic       wcol;        // write collision
    // ------------------------------------------------------------
    // FIFO definitions (4‑entry)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int PTR_W      = $clog2(FIFO_DEPTH);
    typedef struct {
        logic [7:0] mem [FIFO_DEPTH];
        logic [PTR_W-1:0] wr_ptr;
        logic [PTR_W-1:0] rd_ptr;
        logic [2:0]        cnt;      // can count 0..4
    } fifo_t;

    fifo_t w_fifo; // write FIFO (bytes to transmit)
    fifo_t r_fifo; // read FIFO  (received bytes)

    // ------------------------------------------------------------
    // Helper functions
    // ------------------------------------------------------------
    function automatic [11:0] period_for_code (input logic [3:0] code);
        case (code)
            4'h0: period_for_code = 12'd2;
            4'h1: period_for_code = 12'd4;
            4'h2: period_for_code = 12'd8;
            4'h3: period_for_code = 12'd32;
            4'h4: period_for_code = 12'd64;
            4'h5: period_for_code = 12'd16;
            4'h6: period_for_code = 12'd128;
            4'h7: period_for_code = 12'd256;
            4'h8: period_for_code = 12'd512;
            4'h9: period_for_code = 12'd1024;
            4'hA: period_for_code = 12'd2048;
            4'hB: period_for_code = 12'd4096;
            default: period_for_code = 12'd2; // never used codes
        endcase
    endfunction

    // ------------------------------------------------------------
    // Bus interface (Wishbone‑like)
    // ------------------------------------------------------------
    logic access;
    assign access = cyc_i && stb_i;

    // acknowledge generation (single‑cycle ack)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= (access && !ack_o) ? 1'b1 : 1'b0;
        end
    end

    // read data (valid only when ack_o && !we_i)
    always_comb begin
        dat_o = 8'h00;
        if (ack_o && !we_i) begin
            case (adr_i)
                2'd0: dat_o = {spcr_reg[7:5], 1'b1, spcr_reg[3:0]}; // MSTR forced to 1
                2'd1: begin
                    dat_o[7]   = spif;
                    dat_o[6]   = wcol;
                    dat_o[5:4] = 2'b00;
                    dat_o[3]   = (w_fifo.cnt == FIFO_DEPTH);
                    dat_o[2]   = (w_fifo.cnt == 0);
                    dat_o[1]   = (r_fifo.cnt == FIFO_DEPTH);
                    dat_o[0]   = (r_fifo.cnt == 0);
                end
                2'd2: begin
                    // read from read FIFO
                    if (r_fifo.cnt != 0) begin
                        dat_o = r_fifo.mem[r_fifo.rd_ptr];
                    end else begin
                        dat_o = 8'h00;
                    end
                end
                2'd3: dat_o = sper_reg;
                default: dat_o = 8'h00;
            endcase
        end
    end

    // write handling
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= SPCR_RESET;
            sper_reg <= SPER_RESET;
            spif     <= 1'b0;
            wcol     <= 1'b0;
        end else if (ack_o && we_i) begin
            case (adr_i)
                2'd0: begin
                    // Bit4 (MSTR) ignored, other bits stored
                    spcr_reg <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                end
                2'd1: begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                2'd2: begin
                    // SPDR write
                    if (spcr_reg[6]) begin // SPE = 1
                        if (w_fifo.cnt < FIFO_DEPTH) begin
                            w_fifo.mem[w_fifo.wr_ptr] <= dat_i;
                            w_fifo.wr_ptr <= w_fifo.wr_ptr + 1'b1;
                            w_fifo.cnt    <= w_fifo.cnt + 1'b1;
                        end else begin
                            wcol <= 1'b1;
                        end
                    end
                end
                2'd3: sper_reg <= dat_i;
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // FIFO clear on SPE deassert
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // already cleared by reset above
        end else if (ack_o && we_i && adr_i == 2'd0) begin
            // handled in write above
        end
        // SPE change detection
        if (!spcr_reg[6]) begin   // SPE = 0
            w_fifo.cnt <= 3'd0;
            w_fifo.wr_ptr <= '0;
            w_fifo.rd_ptr <= '0;
            r_fifo.cnt <= 3'd0;
            r_fifo.wr_ptr <= '0;
            r_fifo.rd_ptr <= '0;
            spif <= 1'b0;
            wcol <= 1'b0;
        end
    end

    // ------------------------------------------------------------
    // SPI clock generation
    // ------------------------------------------------------------
    logic [11:0] period_clk;      // full period in clk cycles
    logic [11:0] half_period;     // half period
    logic [11:0] clk_cnt;        // counter
    logic        sck_int;        // internal sck before forcing CPOL idle

    // compose rate code {ESPR, SPR}
    logic [3:0] rate_code;
    assign rate_code = {sper_reg[7:6], spcr_reg[1:0]};

    always_comb begin
        period_clk = period_for_code(rate_code);
        half_period = period_clk >> 1;
    end

    // sck generation
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            sck_int  <= 1'b0;
            clk_cnt  <= 12'd0;
        end else if (spcr_reg[6]) begin // SPE = 1
            if (transfer_active) begin
                if (clk_cnt == half_period-1) begin
                    clk_cnt <= 12'd0;
                    sck_int <= ~sck_int;
                end else begin
                    clk_cnt <= clk_cnt + 1'b1;
                end
            end else begin
                // idle: keep at CPOL
                sck_int <= 1'b0;
                clk_cnt <= 12'd0;
            end
        end else begin
            // disabled
            sck_int <= 1'b0;
            clk_cnt <= 12'd0;
        end
    end

    // final sck output (idle level = CPOL)
    always_comb begin
        if (spcr_reg[6]) begin
            // when active, sck_int toggles, otherwise force CPOL
            sck_o = (transfer_active) ? sck_int ^ spcr_reg[3] : spcr_reg[3];
        end else begin
            sck_o = 1'b0;
        end
    end

    // ------------------------------------------------------------
    // SPI transfer state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE,
        RUN
    } spi_state_t;

    spi_state_t state, next_state;
    logic        transfer_active;
    logic [2:0]  bit_cnt;          // 0..7
    logic [7:0]  tx_shift;
    logic [7:0]  rx_shift;
    logic        cpha;
    logic        cpol;

    // combinational next state
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (spcr_reg[6] && w_fifo.cnt != 0) begin
                    next_state = RUN;
                end
            end
            RUN: begin
                if (bit_cnt == 3'd7 && edge_trailing) begin
                    next_state = IDLE;
                end
            end
        endcase
    end

    // edge detection (based on toggle of sck_int)
    logic sck_int_d;
    always_ff @(posedge clk_i) sck_int_d <= sck_int;
    wire edge_leading  = (sck_int != sck_int_d) && (sck_int != spcr_reg[3]); // moving away from CPOL
    wire edge_trailing = (sck_int != sck_int_d) && (sck_int == spcr_reg[3]); // moving to CPOL

    // sequential state update
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state       <= IDLE;
            transfer_active <= 1'b0;
            bit_cnt     <= 3'd0;
            tx_shift    <= 8'd0;
            rx_shift    <= 8'd0;
            mosi_o      <= 1'b0;
        end else begin
            state <= next_state;
            cpha  <= spcr_reg[2];
            cpol  <= spcr_reg[3];
            case (state)
                IDLE: begin
                    if (next_state == RUN) begin
                        // load new byte from write FIFO
                        tx_shift <= w_fifo.mem[w_fifo.rd_ptr];
                        w_fifo.rd_ptr <= w_fifo.rd_ptr + 1'b1;
                        w_fifo.cnt    <= w_fifo.cnt - 1'b1;
                        bit_cnt <= 3'd0;
                        // pre‑load MOSI for CPHA=0
                        if (!spcr_reg[2]) mosi_o <= w_fifo.mem[w_fifo.rd_ptr][7];
                        // start toggling SCK
                        transfer_active <= 1'b1;
                        rx_shift <= 8'd0;
                    end else begin
                        transfer_active <= 1'b0;
                    end
                end
                RUN: begin
                    // handle edges
                    if (edge_leading) begin
                        if (cpha) begin
                            // CPHA=1: output MOSI on leading edge
                            mosi_o <= tx_shift[7-bit_cnt];
                        end else begin
                            // CPHA=0: sample MISO on leading edge
                            rx_shift <= {rx_shift[6:0], miso_i};
                        end
                    end
                    if (edge_trailing) begin
                        if (cpha) begin
                            // CPHA=1: sample MISO on trailing edge
                            rx_shift <= {rx_shift[6:0], miso_i};
                        end else begin
                            // CPHA=0: output MOSI on trailing edge (next bit)
                            if (bit_cnt < 3'd7) begin
                                mosi_o <= tx_shift[7-(bit_cnt+1)];
                            end
                        end
                        // after trailing edge advance bit counter
                        if (bit_cnt == 3'd7) begin
                            // transfer complete
                            transfer_active <= 1'b0;
                            // push received byte into read FIFO (host guarantees space)
                            r_fifo.mem[r_fifo.wr_ptr] <= rx_shift;
                            r_fifo.wr_ptr <= r_fifo.wr_ptr + 1'b1;
                            r_fifo.cnt <= r_fifo.cnt + 1'b1;
                            // SPIF handling
                            if (spif_counter == sper_reg[7:6]) begin
                                spif <= 1'b1;
                                spif_counter <= 3'd0;
                            end else begin
                                spif_counter <= spif_counter + 1'b1;
                            end
                        end else begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end
                    end
                end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Transfer counter for SPIF (ICNT+1)
    // ------------------------------------------------------------
    logic [2:0] spif_counter; // up to 7 (ICNT max 3)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif_counter <= 3'd0;
        end else if (!spcr_reg[6]) begin
            spif_counter <= 3'd0;
        end else if (state == RUN && edge_trailing && bit_cnt == 3'd7) begin
            // Counter already updated in main FSM block
        end
    end

    // ------------------------------------------------------------
    // Interrupt output
    // ------------------------------------------------------------
    always_comb begin
        inta_o = (spif && spcr_reg[7]) ? 1'b1 : 1'b0;
    end

endmodule
