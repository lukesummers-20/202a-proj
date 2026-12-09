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
    logic [7:0] spcr_reg;   // Control register
    logic [7:0] sper_reg;   // Extension register
    logic [7:0] spsr_flags; // Flags: bit7=SPIF, bit6=WCOL (others computed)

    // ------------------------------------------------------------
    // FIFO definitions (4‑deep)
    // ------------------------------------------------------------
    typedef logic [7:0] fifo_t[3:0];

    fifo_t w_fifo, r_fifo;
    logic [1:0] w_wr_ptr, w_rd_ptr;
    logic [1:0] r_wr_ptr, r_rd_ptr;
    logic [2:0] w_cnt; // 0‑4
    logic [2:0] r_cnt; // 0‑4

    // ------------------------------------------------------------
    // Transfer engine state
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE,
        ACTIVE
    } state_t;

    state_t        tx_state;
    logic [7:0]    tx_shift;
    logic [7:0]    rx_shift;
    logic [2:0]    bit_cnt;        // 0‑7
    logic [11:0]   half_cnt;      // counts clk cycles for half‑period
    logic          edge_leading;  // 1 = leading edge after toggle
    logic          sck_int;       // internal sck
    logic          mosi_int;      // internal mosi
    logic [3:0]    rate_code;     // {ESPR,SPR}
    logic [11:0]   half_period;   // half period length in clk cycles
    logic [3:0]    block_cnt;     // transfers in current block

    // ------------------------------------------------------------
    // Flag and interrupt handling
    // ------------------------------------------------------------
    assign inta_o = spsr_flags[7] && spcr_reg[7]; // SPIF && SPIE

    // ------------------------------------------------------------
    // Rate code to half‑period conversion
    // ------------------------------------------------------------
    assign rate_code = {sper_reg[1:0], spcr_reg[1:0]};
    always_comb begin
        unique case (rate_code)
            4'b0000: half_period = 12'd1;    // period 2
            4'b0001: half_period = 12'd2;    // period 4
            4'b0010: half_period = 12'd4;    // period 8
            4'b0011: half_period = 12'd16;   // period 32
            4'b0100: half_period = 12'd32;   // period 64
            4'b0101: half_period = 12'd8;    // period 16
            4'b0110: half_period = 12'd64;   // period 128
            4'b0111: half_period = 12'd128;  // period 256
            4'b1000: half_period = 12'd256;  // period 512
            4'b1001: half_period = 12'd512;  // period 1024
            4'b1010: half_period = 12'd1024; // period 2048
            4'b1011: half_period = 12'd2048; // period 4096
            default: half_period = 12'd1;
        endcase
    end

    // ------------------------------------------------------------
    // Asynchronous reset (active low)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // registers
            spcr_reg   <= 8'h10;   // SPE=0, MSTR=1, rest 0
            sper_reg   <= 8'h00;
            spsr_flags <= 8'h00;

            // FIFOs
            w_wr_ptr   <= 2'd0;
            w_rd_ptr   <= 2'd0;
            r_wr_ptr   <= 2'd0;
            r_rd_ptr   <= 2'd0;
            w_cnt      <= 3'd0;
            r_cnt      <= 3'd0;

            // bus interface
            ack_o      <= 1'b0;
            dat_o      <= 8'd0;

            // transfer engine
            tx_state   <= IDLE;
            sck_int    <= 1'b0;
            mosi_int   <= 1'b0;
            half_cnt   <= 12'd0;
            edge_leading <= 1'b0;
            bit_cnt    <= 3'd0;
            block_cnt  <= 4'd0;
        end else begin
            // ----------------------------------------------------
            // Bus acknowledge handling (B1, B2)
            // ----------------------------------------------------
            if (ack_o) begin
                ack_o <= 1'b0;
            end else if (cyc_i && stb_i) begin
                ack_o <= 1'b1;
            end

            // ----------------------------------------------------
            // Bus transaction handling (first cycle of access)
            // ----------------------------------------------------
            if (cyc_i && stb_i && !ack_o) begin
                if (we_i) begin                // write access
                    unique case (adr_i)
                        2'd0: begin            // SPCR
                            spcr_reg <= dat_i;
                        end
                        2'd1: begin            // SPSR – clear flags
                            if (dat_i[7]) spsr_flags[7] <= 1'b0; // clear SPIF
                            if (dat_i[6]) spsr_flags[6] <= 1'b0; // clear WCOL
                        end
                        2'd2: begin            // SPDR – write FIFO
                            if (w_cnt == 3'd4) begin
                                spsr_flags[6] <= 1'b1; // set WCOL
                            end else begin
                                w_fifo[w_wr_ptr] <= dat_i;
                                w_wr_ptr <= w_wr_ptr + 2'd1;
                                w_cnt    <= w_cnt + 3'd1;
                            end
                        end
                        2'd3: begin            // SPER
                            sper_reg <= dat_i;
                        end
                        default: ; // ignore
                    endcase
                end else begin                 // read access
                    unique case (adr_i)
                        2'd0: begin            // SPCR (bit4 forced to 1)
                            dat_o <= {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                        end
                        2'd1: begin            // SPSR
                            dat_o <= { spsr_flags[7], spsr_flags[6], 2'b00,
                                       (w_cnt == 3'd4),   // WFFULL
                                       (w_cnt == 3'd0),   // WFEMPTY
                                       (r_cnt == 3'd4),   // RFFULL
                                       (r_cnt == 3'd0) }; // RFEMPTY
                        end
                        2'd2: begin            // SPDR – read FIFO
                            dat_o <= r_fifo[r_rd_ptr];
                            if (r_cnt != 3'd0) begin
                                r_rd_ptr <= r_rd_ptr + 2'd1;
                                r_cnt    <= r_cnt - 3'd1;
                            end
                        end
                        2'd3: begin            // SPER
                            dat_o <= sper_reg;
                        end
                        default: dat_o <= 8'd0;
                    endcase
                end
            end

            // ----------------------------------------------------
            // Core enable/disable handling (SPE)
            // ----------------------------------------------------
            if (!spcr_reg[6]) begin // SPE = 0  → disabled
                // abort any ongoing transfer
                tx_state    <= IDLE;
                sck_int     <= 1'b0;
                mosi_int    <= 1'b0;
                half_cnt    <= 12'd0;
                edge_leading<= 1'b0;
                bit_cnt     <= 3'd0;
                block_cnt   <= 4'd0;
                // clear FIFOs
                w_wr_ptr    <= 2'd0;
                w_rd_ptr    <= 2'd0;
                r_wr_ptr    <= 2'd0;
                r_rd_ptr    <= 2'd0;
                w_cnt       <= 3'd0;
                r_cnt       <= 3'd0;
                // clear flags
                spsr_flags[7] <= 1'b0; // SPIF
                // note: WCOL is not cleared here (only by SPSR write)
            end else begin // SPE = 1 → enabled
                // ------------------------------------------------
                // Transfer state machine
                // ------------------------------------------------
                case (tx_state)
                    IDLE: begin
                        // start a new transfer if data pending
                        if (w_cnt != 3'd0) begin
                            // fetch byte from write FIFO
                            tx_shift <= w_fifo[w_rd_ptr];
                            w_rd_ptr <= w_rd_ptr + 2'd1;
                            w_cnt    <= w_cnt - 3'd1;

                            // initialise shift registers
                            rx_shift <= 8'd0;
                            bit_cnt  <= 3'd0;
                            // sck starts at CPOL
                            sck_int  <= spcr_reg[3];
                            // start counting half periods
                            half_cnt <= half_period - 12'd1;
                            edge_leading <= 1'b0; // next toggle will be leading
                            tx_state <= ACTIVE;
                        end else begin
                            // idle sck at CPOL level
                            sck_int <= spcr_reg[3];
                        end
                    end
                    ACTIVE: begin
                        if (half_cnt == 12'd0) begin
                            // toggle SCK
                            sck_int <= ~sck_int;
                            // determine if this edge is leading (away from CPOL)
                            edge_leading <= (sck_int != spcr_reg[3]);

                            // ----------------------------------------------------------------
                            // SPI bit handling according to CPHA (spcr_reg[2])
                            // ----------------------------------------------------------------
                            if (edge_leading) begin
                                // leading edge
                                if (spcr_reg[2] == 1'b0) begin
                                    // CPHA = 0 : sample MISO
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                end else begin
                                    // CPHA = 1 : output MOSI
                                    mosi_int <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge (return to CPOL)
                                if (spcr_reg[2] == 1'b0) begin
                                    // CPHA = 0 : output MOSI
                                    mosi_int <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                end else begin
                                    // CPHA = 1 : sample MISO
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                end
                            end

                            // after trailing edge, count bits
                            if (!edge_leading) begin
                                if (bit_cnt == 3'd7) begin
                                    // byte transfer complete
                                    // push received byte to read FIFO if space
                                    if (r_cnt != 3'd4) begin
                                        r_fifo[r_wr_ptr] <= rx_shift;
                                        r_wr_ptr <= r_wr_ptr + 2'd1;
                                        r_cnt    <= r_cnt + 3'd1;
                                    end
                                    // block counter for SPIF
                                    block_cnt <= block_cnt + 4'd1;
                                    if (block_cnt + 4'd1 == (sper_reg[7:6] + 4'd1)) begin
                                        spsr_flags[7] <= 1'b1; // set SPIF
                                        block_cnt <= 4'd0;
                                    end
                                    // finish transfer, may start next immediately
                                    tx_state <= IDLE;
                                    // ensure sck returns to CPOL after next half‑period
                                end else begin
                                    bit_cnt <= bit_cnt + 3'd1;
                                end
                            end

                            // reload half‑period counter
                            half_cnt <= half_period - 12'd1;
                        end else begin
                            half_cnt <= half_cnt - 12'd1;
                        end
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign sck_o   = sck_int;
    assign mosi_o  = mosi_int;

endmodule
