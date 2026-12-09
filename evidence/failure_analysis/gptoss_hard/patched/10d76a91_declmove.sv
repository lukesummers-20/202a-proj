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
    // SPCR (address 0)
    logic [1:0] spcr_spr;          // bits 1:0
    logic       spcr_cpha;         // bit 2
    logic       spcr_cpol;         // bit 3
    logic       spcr_spe;          // bit 6
    logic       spcr_spie;         // bit 7
    logic       spcr_reserved;     // bit 5 (stored, no function)

    // SPSR (address 1) – status bits
    logic       spsr_rfempty;      // bit 0  (read FIFO empty)
    logic       spsr_rffull;       // bit 1
    logic       spsr_wfempty;      // bit 2
    logic       spsr_wffull;       // bit 3
    // bits 4,5 are always zero on read
    logic       spsr_wcol;         // bit 6
    logic       spsr_spif;         // bit 7

    // SPER (address 3)
    logic [1:0] sper_esp;           // bits 1:0
    logic [1:0] sper_icnt;          // bits 7:6
    logic [3:0] sper_reserved;      // bits 5:2 (stored)

    // Write FIFO (4‑depth)
    logic [7:0] w_fifo   [0:3];
    logic [1:0] w_wr_ptr;
    logic [1:0] w_rd_ptr;
    logic [2:0] w_cnt;              // 0‑4

    // Read FIFO (4‑depth)
    logic [7:0] r_fifo   [0:3];
    logic [1:0] r_wr_ptr;
    logic [1:0] r_rd_ptr;
    logic [2:0] r_cnt;              // 0‑4

    // ------------------------------------------------------------
    // Bus interface – acknowledge and data output
    // ------------------------------------------------------------
    logic bus_req;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o    <= 1'b0;
            bus_req  <= 1'b0;
        end else begin
            if (ack_o) begin
                ack_o   <= 1'b0;
                bus_req <= 1'b0;
            end else if (cyc_i && stb_i) begin
                ack_o   <= 1'b1;          // one‑cycle ACK
                bus_req <= 1'b1;
            end else begin
                ack_o   <= 1'b0;
                bus_req <= 1'b0;
            end
        end
    end

    // -----------------------------------------------------------------
    // Register read data (combinational)
    // -----------------------------------------------------------------
    logic [7:0] read_data;
    always_comb begin
        case (adr_i)
            2'd0: begin // SPCR
                read_data = {
                    spcr_spie,
                    spcr_spe,
                    spcr_reserved,
                    1'b1,                // MSTR always reads 1
                    spcr_cpol,
                    spcr_cpha,
                    spcr_spr
                };
            end
            2'd1: begin // SPSR
                read_data = {
                    spsr_spif,
                    spsr_wcol,
                    2'b00,
                    spsr_wffull,
                    spsr_wfempty,
                    spsr_rffull,
                    spsr_rfempty
                };
            end
            2'd2: begin // SPDR (read FIFO)
                if (r_cnt != 0) begin
                    read_data = r_fifo[r_rd_ptr];
                end else begin
                    read_data = 8'h00;
                end
            end
            2'd3: begin // SPER
                read_data = {
                    sper_icnt,
                    sper_reserved,
                    sper_esp
                };
            end
            default: read_data = 8'h00;
        endcase
    end

    // Capture read data on ACK
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            dat_o <= 8'h00;
        end else if (ack_o) begin
            dat_o <= read_data;
        end
    end

    // -----------------------------------------------------------------
    // Register write handling
    // -----------------------------------------------------------------
    // Write collision flag
    logic wcol_flag;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // SPCR reset = 0x10  (SPIE=0 SPE=0 SPR=0 CPHA=0 CPOL=0 reserved=0)
            spcr_spr       <= 2'b00;
            spcr_cpha      <= 1'b0;
            spcr_cpol      <= 1'b0;
            spcr_spe       <= 1'b0;
            spcr_spie      <= 1'b0;
            spcr_reserved  <= 1'b0;
            // SPSR reset = 0x05 (WFEMPTY=1, WFFULL=0, RFEMPTY=1, RFFULL=0, SPIF=0, WCOL=0)
            spsr_wfempty   <= 1'b1;
            spsr_wffull    <= 1'b0;
            spsr_rfempty   <= 1'b1;
            spsr_rffull    <= 1'b0;
            spsr_wcol      <= 1'b0;
            spsr_spif      <= 1'b0;
            // SPER reset = 0x00
            sper_esp       <= 2'b00;
            sper_icnt      <= 2'b00;
            sper_reserved  <= 4'b0000;
            // FIFOs empty
            w_cnt          <= 3'd0;
            w_wr_ptr       <= 2'd0;
            w_rd_ptr       <= 2'd0;
            r_cnt          <= 3'd0;
            r_wr_ptr       <= 2'd0;
            r_rd_ptr       <= 2'd0;
            wcol_flag      <= 1'b0;
        end else begin
            // Handle writes only when a bus request is present and we_i is high
            if (bus_req && we_i) begin
                case (adr_i)
                    2'd0: begin // SPCR
                        spcr_spr       <= dat_i[1:0];
                        spcr_cpha      <= dat_i[2];
                        spcr_cpol      <= dat_i[3];
                        // bit 4 (MSTR) ignored – always reads 1
                        spcr_reserved  <= dat_i[5];
                        spcr_spe       <= dat_i[6];
                        spcr_spie      <= dat_i[7];
                    end
                    2'd1: begin // SPSR – only clear bits
                        if (dat_i[7]) spsr_spif <= 1'b0;
                        if (dat_i[6]) spsr_wcol <= 1'b0;
                    end
                    2'd2: begin // SPDR – write to write FIFO
                        if (w_cnt < 4) begin
                            w_fifo[w_wr_ptr] <= dat_i;
                            w_wr_ptr <= w_wr_ptr + 1'b1;
                            w_cnt    <= w_cnt + 1'b1;
                        end else begin
                            wcol_flag <= 1'b1;          // set collision flag
                        end
                    end
                    2'd3: begin // SPER
                        sper_esp      <= dat_i[1:0];
                        sper_reserved <= dat_i[5:2];
                        sper_icnt    <= dat_i[7:6];
                    end
                endcase
            end
            // Clear write‑collision flag only on explicit clear via SPSR write
            if (bus_req && we_i && adr_i == 2'd1 && dat_i[6]) begin
                wcol_flag <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Status flag updates from FIFOs
    // ------------------------------------------------------------
    always_comb begin
        // Write FIFO status
        spsr_wffull  = (w_cnt == 3'd4);
        spsr_wfempty = (w_cnt == 3'd0);
        // Read FIFO status
        spsr_rffull  = (r_cnt == 3'd4);
        spsr_rfempty = (r_cnt == 3'd0);
        // Collision flag mirrors internal flag
        spsr_wcol    = wcol_flag;
    end

    // ------------------------------------------------------------
    // Pop read FIFO on read access
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // nothing
        end else if (bus_req && !we_i && adr_i == 2'd2) begin
            if (r_cnt != 0) begin
                r_rd_ptr <= r_rd_ptr + 1'b1;
                r_cnt    <= r_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Interrupt generation
    // ------------------------------------------------------------
    logic int_req;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) int_req <= 1'b0;
        else        int_req <= spsr_spif && spcr_spie;
    end
    assign inta_o = int_req;

    // ------------------------------------------------------------
    // SPI clock generation and data shift engine
    // ------------------------------------------------------------
    // Rate code (ESPR:upper bits, SPR:lower bits)
    logic [3:0] rate_code;
    assign rate_code = {sper_esp, spcr_spr};

    // Divisor lookup (full SCK period in clk_i cycles)
    logic [12:0] divisor;
    always_comb begin
        case (rate_code)
            4'b0000: divisor = 13'd2;
            4'b0001: divisor = 13'd4;
            4'b0010: divisor = 13'd8;
            4'b0011: divisor = 13'd32;
            4'b0100: divisor = 13'd64;
            4'b0101: divisor = 13'd16;
            4'b0110: divisor = 13'd128;
            4'b0111: divisor = 13'd256;
            4'b1000: divisor = 13'd512;
            4'b1001: divisor = 13'd1024;
            4'b1010: divisor = 13'd2048;
            4'b1011: divisor = 13'd4096;
            default: divisor = 13'd2;
        endcase
    end
    // Half period
    logic [12:0] half_period;
    assign half_period = divisor >> 1;

    // Transfer state machine
    typedef enum logic [1:0] {
        IDLE = 2'b00,
        ACTIVE = 2'b01
    } spi_state_t;

    spi_state_t  spi_state;
    logic [12:0] clk_div_cnt;      // counts the half‑period
    logic [2:0]  bit_cnt;          // counts bits transferred (0‑8)
    logic [7:0]  tx_shift;         // transmit shift register
    logic [7:0]  rx_shift;         // receive shift register

    // Block counter for SPIF (ICNT+1 transfers per block)
    logic [1:0] icnt_reg;          // stored value from SPER
    logic [1:0] block_cnt;
    logic       spif_pending;      // internal flag before being written to SPSR

    // -----------------------------------------------------------------
    // Transfer logic
    // -----------------------------------------------------------------
    logic  leading_edge; // moved decl
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spi_state      <= IDLE;
            sck_o          <= 1'b0;
            mosi_o         <= 1'b0;
            clk_div_cnt    <= 13'd0;
            bit_cnt        <= 3'd0;
            tx_shift       <= 8'd0;
            rx_shift       <= 8'd0;
            icnt_reg       <= 2'd0;
            block_cnt      <= 2'd0;
            spif_pending   <= 1'b0;
            spsr_spif      <= 1'b0;
        end else begin
            // --------------------------------------------------------
            // Asynchronous disable (SPE = 0)
            // --------------------------------------------------------
            if (!spcr_spe) begin
                spi_state    <= IDLE;
                sck_o        <= 1'b0;
                mosi_o       <= 1'b0;
                clk_div_cnt  <= 13'd0;
                bit_cnt      <= 3'd0;
                // clear FIFOs and status
                w_cnt        <= 3'd0;
                w_wr_ptr     <= 2'd0;
                w_rd_ptr     <= 2'd0;
                r_cnt        <= 3'd0;
                r_wr_ptr     <= 2'd0;
                r_rd_ptr     <= 2'd0;
                spsr_spif    <= 1'b0;
                spif_pending <= 1'b0;
                block_cnt    <= 2'd0;
                // WCOL already cleared by SPSR write
            end else begin
                // ----------------------------------------------------
                // Normal operation (SPE = 1)
                // ----------------------------------------------------
                // Capture ICNT (block size - 1)
                icnt_reg <= sper_icnt;

                case (spi_state)
                    IDLE: begin
                        // start a new transfer if data present
                        if (w_cnt != 0) begin
                            // load byte from write FIFO
                            tx_shift    <= w_fifo[w_rd_ptr];
                            w_rd_ptr    <= w_rd_ptr + 1'b1;
                            w_cnt       <= w_cnt - 1'b1;
                            // initialise counters
                            clk_div_cnt <= 13'd0;
                            bit_cnt     <= 3'd0;
                            // idle clock level
                            sck_o       <= spcr_cpol;
                            // first MOSI bit present before first leading edge
                            mosi_o      <= w_fifo[w_rd_ptr][7];
                            spi_state   <= ACTIVE;
                        end else begin
                            // no data – keep bus idle
                            sck_o   <= spcr_cpol;
                            mosi_o  <= 1'b0;
                        end
                    end
                    ACTIVE: begin
                        // Clock divider – generate half‑period toggles
                        if (clk_div_cnt == half_period - 1) begin
                            clk_div_cnt <= 13'd0;
                            // toggle SCK
                            sck_o <= ~sck_o;
                            // Determine whether this edge is leading (away from CPOL)
                            // After toggle, sck_o == ~previous; leading edge when new level != CPOL
                            leading_edge = (sck_o != spcr_cpol);

                            // ----------------------------------------------------------------
                            // Data handling according to CPHA and edge type
                            // ----------------------------------------------------------------
                            if (leading_edge) begin
                                if (!spcr_cpha) begin
                                    // CPHA = 0 – leading edge = sample MISO
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                    bit_cnt  <= bit_cnt + 1'b1;
                                end else begin
                                    // CPHA = 1 – leading edge = shift MOSI
                                    // shift tx and present next bit
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                    mosi_o   <= tx_shift[6];
                                end
                            end else begin // trailing edge
                                if (!spcr_cpha) begin
                                    // CPHA = 0 – trailing edge = shift MOSI
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                    mosi_o   <= tx_shift[6];
                                end else begin
                                    // CPHA = 1 – trailing edge = sample MISO
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                    bit_cnt  <= bit_cnt + 1'b1;
                                end
                            end

                            // ------------------------------------------------------------
                            // Transfer completion
                            // ------------------------------------------------------------
                            if (bit_cnt == 3'd8) begin
                                // push received byte into read FIFO
                                if (r_cnt < 4) begin
                                    r_fifo[r_wr_ptr] <= rx_shift;
                                    r_wr_ptr          <= r_wr_ptr + 1'b1;
                                    r_cnt             <= r_cnt + 1'b1;
                                end
                                // Block counter handling for SPIF
                                if (block_cnt == icnt_reg) begin
                                    spif_pending <= 1'b1;
                                    block_cnt    <= 2'd0;
                                end else begin
                                    block_cnt <= block_cnt + 1'b1;
                                end

                                // Transfer finished – return to IDLE
                                spi_state <= IDLE;
                                sck_o     <= spcr_cpol; // idle level
                            end
                        end else begin
                            clk_div_cnt <= clk_div_cnt + 1'b1;
                        end
                    end
                    default: spi_state <= IDLE;
                endcase

                // update SPSR SPIF from pending flag
                if (spif_pending) begin
                    spsr_spif    <= 1'b1;
                    spif_pending <= 1'b0;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Ensure sck_o is forced to 0 when SPE = 0 (as per spec)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) sck_o <= 1'b0;
        else if (!spcr_spe) sck_o <= 1'b0;
        // otherwise sck_o is driven by the state machine above
    end

endmodule
