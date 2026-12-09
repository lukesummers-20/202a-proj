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
    // Register fields
    // ------------------------------------------------------------
    // SPCR (address 0)
    logic [7:0] spcr_reg;
    // SPSR bits that are stored
    logic       spif;
    logic       wcol;
    // SPER (address 3)
    logic [7:0] sper_reg;

    // ------------------------------------------------------------
    // Register field extracts (combinatorial)
    // ------------------------------------------------------------
    logic [1:0] spr; assign spr = spcr_reg[1:0];               // lower rate bits
    logic       cpha; assign cpha = spcr_reg[2];
    logic       cpol; assign cpol = spcr_reg[3];
    logic       spe; assign spe = spcr_reg[6];
    logic       spie; assign spie = spcr_reg[7];
    logic [1:0] espr; assign espr = sper_reg[7:6];
    logic [1:0] icnt; assign icnt = sper_reg[1:0];

    // ------------------------------------------------------------
    // Rate code and period calculation
    // ------------------------------------------------------------
    logic [3:0] rate_code; assign rate_code = {espr, spr};
    logic [12:0] period;         // full period in clk_i cycles
    logic [12:0] half_period;    // half period

    always_comb begin
        unique case (rate_code)
            4'b0000: period = 13'd2;
            4'b0001: period = 13'd4;
            4'b0010: period = 13'd8;
            4'b0011: period = 13'd32;
            4'b0100: period = 13'd64;
            4'b0101: period = 13'd16;
            4'b0110: period = 13'd128;
            4'b0111: period = 13'd256;
            4'b1000: period = 13'd512;
            4'b1001: period = 13'd1024;
            4'b1010: period = 13'd2048;
            4'b1011: period = 13'd4096;
            default: period = 13'd2;
        endcase
        half_period = period >> 1;
    end

    // ------------------------------------------------------------
    // FIFO definitions (depth 4)
    // ------------------------------------------------------------
    typedef logic [7:0] fifo_t [0:3];

    fifo_t wfifo;
    fifo_t rfifo;

    logic [1:0] wfifo_wp, wfifo_rp;
    logic [1:0] rfifo_wp, rfifo_rp;
    logic [2:0] wfifo_cnt; // 0..4
    logic [2:0] rfifo_cnt; // 0..4

    // ------------------------------------------------------------
    // Transfer control
    // ------------------------------------------------------------
    typedef enum logic [1:0] { IDLE, ACTIVE } state_t;
    state_t  tr_state, tr_state_nxt;

    logic [12:0] sck_div_cnt;   // counts down half‑period
    logic        sck_reg;       // current SCK level
    logic        sck_prev;      // previous SCK level (for edge detection)
    logic [7:0]  tx_shift;
    logic [7:0]  rx_shift;
    logic [2:0]  bit_idx;       // 0..7
    logic        transfer_active;

    // ------------------------------------------------------------
    // Block counter for SPIF
    // ------------------------------------------------------------
    logic [1:0] blk_cnt;        // counts transfers in current block

    // ------------------------------------------------------------
    // Status flag wires (derived from FIFOs)
    // ------------------------------------------------------------
    logic wfempty; assign wfempty = (wfifo_cnt == 0);
    logic wffull; assign wffull = (wfifo_cnt == 4);
    logic rfempty; assign rfempty = (rfifo_cnt == 0);
    logic rffull; assign rffull = (rfifo_cnt == 4);

    // ------------------------------------------------------------
    // Bus acknowledge (single cycle pulse while request high)
    // ------------------------------------------------------------
    assign ack_o = cyc_i && stb_i;

    // ------------------------------------------------------------
    // Read data (combinational)
    // ------------------------------------------------------------
    always_comb begin
        dat_o = 8'b0;
        unique case (adr_i)
            2'b00: begin               // SPCR
                dat_o = spcr_reg;
                dat_o[4] = 1'b1;       // MSTR reads as 1
            end
            2'b01: begin               // SPSR
                dat_o = {spif, wcol, 2'b00, wffull, wfempty, rffull, rfempty};
            end
            2'b10: begin               // SPDR (read from read FIFO)
                if (rfifo_cnt != 0)
                    dat_o = rfifo[rfifo_rp];
                else
                    dat_o = 8'b0;
            end
            2'b11: dat_o = sper_reg;  // SPER
            default: dat_o = 8'b0;
        endcase
    end

    // ------------------------------------------------------------
    // FIFO pop on read of SPDR
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // async reset – all registers cleared below
        end else begin
            if (cyc_i && stb_i && !we_i && adr_i == 2'b10 && rfifo_cnt != 0) begin
                rfifo_rp <= rfifo_rp + 2'd1;
                rfifo_cnt <= rfifo_cnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------
    logic  leading_edge; // moved decl
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // --------- reset state ----------
            spcr_reg      <= 8'h10;        // SPE=0, CPOL=0, CPHA=0, SPR=0
            sper_reg      <= 8'h00;
            spif          <= 1'b0;
            wcol          <= 1'b0;
            // FIFOs
            wfifo_wp      <= 2'd0;
            wfifo_rp      <= 2'd0;
            rfifo_wp      <= 2'd0;
            rfifo_rp      <= 2'd0;
            wfifo_cnt     <= 3'd0;
            rfifo_cnt     <= 3'd0;
            // Transfer
            sck_reg       <= 1'b0;
            sck_div_cnt   <= 13'd0;
            tx_shift      <= 8'd0;
            rx_shift      <= 8'd0;
            bit_idx       <= 3'd0;
            transfer_active <= 1'b0;
            blk_cnt       <= 2'd0;
        end else begin
            // --------- bus write handling ----------
            if (cyc_i && stb_i && we_i) begin
                unique case (adr_i)
                    2'b00: spcr_reg <= dat_i;                     // SPCR
                    2'b01: begin                                  // SPSR write - clear flags
                        if (dat_i[7]) spif <= 1'b0;               // clear SPIF
                        if (dat_i[6]) wcol <= 1'b0;               // clear WCOL
                    end
                    2'b10: begin                                  // SPDR write
                        if (spe) begin
                            if (wfifo_cnt < 4) begin
                                wfifo[wfifo_wp] <= dat_i;
                                wfifo_wp <= wfifo_wp + 2'd1;
                                wfifo_cnt <= wfifo_cnt + 3'd1;
                            end else begin
                                wcol <= 1'b1;                     // write collision
                            end
                        end
                    end
                    2'b11: sper_reg <= dat_i;                     // SPER
                    default: ; // nothing
                endcase
            end

            // --------- core disable handling (SPE=0) ----------
            if (!spe) begin
                // abort any transfer
                transfer_active <= 1'b0;
                sck_reg         <= cpol;          // idle level
                // clear FIFOs and flags
                wfifo_wp        <= 2'd0;
                wfifo_rp        <= 2'd0;
                rfifo_wp        <= 2'd0;
                rfifo_rp        <= 2'd0;
                wfifo_cnt       <= 3'd0;
                rfifo_cnt       <= 3'd0;
                wcol            <= 1'b0;
                spif            <= 1'b0;
                blk_cnt         <= 2'd0;
            end

            // --------- start new transfer if possible ----------
            if (!transfer_active && spe && (wfifo_cnt != 0)) begin
                // load byte from write FIFO
                tx_shift          <= wfifo[wfifo_rp];
                wfifo_rp          <= wfifo_rp + 2'd1;
                wfifo_cnt         <= wfifo_cnt - 3'd1;
                // prepare receive register
                rx_shift          <= 8'd0;
                bit_idx           <= 3'd0;
                // according to CPHA, drive MOSI before first leading edge
                if (!cpha) mosi_o <= wfifo[wfifo_rp][7];
                // initialise SCK generator
                sck_div_cnt       <= half_period - 1;
                sck_reg           <= cpol;          // idle level
                sck_prev          <= cpol;
                transfer_active   <= 1'b1;
            end

            // --------- transfer state machine ----------
            if (transfer_active) begin
                if (sck_div_cnt == 0) begin
                    // toggle SCK
                    sck_prev <= sck_reg;
                    sck_reg  <= ~sck_reg;
                    sck_div_cnt <= half_period - 1;

                    // determine edge type
                    // leading edge = transition from CPOL to !CPOL
                    // trailing edge = transition from !CPOL to CPOL
                    leading_edge = (sck_prev == cpol);

                    if (leading_edge) begin
                        // leading edge actions
                        if (!cpha) begin
                            // CPHA = 0 – sample MISO
                            rx_shift[bit_idx] <= miso_i;
                        end else begin
                            // CPHA = 1 – drive MOSI
                            mosi_o <= tx_shift[7];
                        end
                    end else begin
                        // trailing edge actions
                        if (!cpha) begin
                            // CPHA = 0 – drive MOSI
                            mosi_o <= tx_shift[7];
                        end else begin
                            // CPHA = 1 – sample MISO
                            rx_shift[bit_idx] <= miso_i;
                        end
                        // after trailing edge shift registers and advance bit index
                        tx_shift <= {tx_shift[6:0], 1'b0};
                        if (bit_idx == 3'd7) begin
                            // transfer complete
                            transfer_active <= 1'b0;
                            // push received byte to read FIFO
                            if (rfifo_cnt < 4) begin
                                rfifo[rfifo_wp] <= rx_shift;
                                rfifo_wp <= rfifo_wp + 2'd1;
                                rfifo_cnt <= rfifo_cnt + 3'd1;
                            end
                            // block counter for SPIF
                            if (blk_cnt == icnt) begin
                                spif   <= 1'b1;
                                blk_cnt <= 2'd0;
                            end else begin
                                blk_cnt <= blk_cnt + 2'd1;
                            end
                        end else begin
                            bit_idx <= bit_idx + 3'd1;
                        end
                    end
                end else begin
                    sck_div_cnt <= sck_div_cnt - 13'd1;
                end
            end else begin
                // no active transfer – keep SCK at idle level
                sck_reg <= cpol;
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign sck_o = sck_reg;
    assign inta_o = spif && spie;

endmodule
