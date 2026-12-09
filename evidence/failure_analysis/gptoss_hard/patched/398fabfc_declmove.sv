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
    // -------------------------------------------------------------
    // Register definitions and reset values
    // -------------------------------------------------------------
    logic [7:0] spcr_reg;   // SPCR – control register
    logic [7:0] spor_reg;    // SPER – extension register
    logic       spif;       // SPI transfer complete flag
    logic       wcol;       // Write collision flag

    // Reset values
    localparam logic [7:0] SPCR_RESET = 8'h10;
    localparam logic [7:0] SPER_RESET = 8'h00;

    // -------------------------------------------------------------
    // Bus interface
    // -------------------------------------------------------------
    // Acknowledge: high for exactly one cycle when a valid access is seen
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            ack_o <= 1'b0;
        else
            ack_o <= (cyc_i && stb_i);
    end

    // -------------------------------------------------------------
    // Register read data (combinational)
    // -------------------------------------------------------------
    // FIFO status flags
    logic wf_full, wf_empty, rf_full, rf_empty;
    // Status register bits
    logic wffull, wfempty, rffull, rfempty;

    // Compose SPSR read data
    logic [7:0] spsr_read;
    assign spsr_read = { spif,
                         wcol,
                         2'b00,
                         wffull,
                         wfempty,
                         rffull,
                         rfempty };

    // SPCR read (MSTR bit forced to 1 on read)
    logic [7:0] spcr_read;
    assign spcr_read = spcr_reg | 8'h10; // bit4 = 1

    // SPER read
    logic [7:0] spor_read;
    assign spor_read = spor_reg;

    // Data register read (oldest byte from read FIFO)
    logic [7:0] spdr_read;
    assign spdr_read = rf_mem[rf_head];

    // Multiplexer for read data
    always_comb begin
        unique case (adr_i)
            2'd0: dat_o = spcr_read;
            2'd1: dat_o = spsr_read;
            2'd2: dat_o = spdr_read;
            2'd3: dat_o = spor_read;
            default: dat_o = 8'h00;
        endcase
    end

    // -------------------------------------------------------------
    // Registers write handling
    // -------------------------------------------------------------
    // Write enable for each register
    logic wr_spcr, wr_spor, wr_spsr, wr_spdr;
    assign wr_spcr = (cyc_i && stb_i && we_i && (adr_i == 2'd0));
    assign wr_spor = (cyc_i && stb_i && we_i && (adr_i == 2'd3));
    assign wr_spsr = (cyc_i && stb_i && we_i && (adr_i == 2'd1));
    assign wr_spdr = (cyc_i && stb_i && we_i && (adr_i == 2'd2));

    // -------------------------------------------------------------
    // FIFO implementation (4‑byte deep)
    // -------------------------------------------------------------
    // Write FIFO
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_head, wf_tail;
    logic [2:0] wf_cnt; // 0‑4

    // Read FIFO
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_head, rf_tail;
    logic [2:0] rf_cnt; // 0‑4

    assign wf_full  = (wf_cnt == 3'd4);
    assign wf_empty = (wf_cnt == 3'd0);
    assign rf_full  = (rf_cnt == 3'd4);
    assign rf_empty = (rf_cnt == 3'd0);

    assign wffull  = wf_full;
    assign wfempty = wf_empty;
    assign rffull  = rf_full;
    assign rfempty = rf_empty;

    // -------------------------------------------------------------
    // Transfer block counter for SPIF
    // -------------------------------------------------------------
    logic [1:0] icnt;               // from SPER[7:6]
    logic [1:0] trans_block_cnt;    // counts completed transfers modulo (ICNT+1)

    // -------------------------------------------------------------
    // Control bits extraction
    // -------------------------------------------------------------
    logic spi_e, spe, cpol, cpha;
    logic [1:0] spr, espr;
    assign spi_e = spcr_reg[7];
    assign spe   = spcr_reg[6];
    assign cpol  = spcr_reg[3];
    assign cpha  = spcr_reg[2];
    assign spr   = spcr_reg[1:0];
    assign espr  = spor_reg[1:0];
    assign icnt  = spor_reg[7:6];

    // -------------------------------------------------------------
    // Clock divider lookup (half period in clk_i cycles)
    // -------------------------------------------------------------
    function automatic logic [11:0] half_period_lookup (input logic [3:0] rate);
        // Returns number of clk cycles per half SPI clock period
        case (rate)
            4'd0 : half_period_lookup = 12'd1;   // 2 cycles total
            4'd1 : half_period_lookup = 12'd2;   // 4
            4'd2 : half_period_lookup = 12'd4;   // 8
            4'd3 : half_period_lookup = 12'd16;  // 32
            4'd4 : half_period_lookup = 12'd32;  // 64
            4'd5 : half_period_lookup = 12'd8;   // 16
            4'd6 : half_period_lookup = 12'd64; // 128
            4'd7 : half_period_lookup = 12'd128; //256
            4'd8 : half_period_lookup = 12'd256; //512
            4'd9 : half_period_lookup = 12'd512; //1024
            4'd10: half_period_lookup = 12'd1024; //2048
            4'd11: half_period_lookup = 12'd2048; //4096
            default: half_period_lookup = 12'd1; // never used
        endcase
    endfunction

    logic [11:0] half_period; // number of clk cycles per half period
    assign half_period = half_period_lookup({espr, spr});

    // -------------------------------------------------------------
    // Transfer engine state machine
    // -------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE   = 2'b00,
        ST_ACTIVE = 2'b01
    } spi_state_t;

    spi_state_t state, next_state;
    logic [2:0] bit_cnt;               // 0‑8 (8 = done)
    logic [11:0] half_cnt;            // countdown for half‑period
    logic        sck_int;              // internal SCK before CPOL XOR
    logic [7:0]  tx_shift, rx_shift;   // shift registers
    logic        leading_edge;         // true on leading edge
    logic        toggle_edge;          // one‑cycle pulse when half_cnt reaches 0

    // -------------------------------------------------------------
    // Update state and counters
    // -------------------------------------------------------------
    logic  push_wf; // moved decl
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous reset (active low)
            spcr_reg          <= SPCR_RESET;
            spor_reg          <= SPER_RESET;
            spif              <= 1'b0;
            wcol              <= 1'b0;
            wf_head           <= 2'd0;
            wf_tail           <= 2'd0;
            wf_cnt            <= 3'd0;
            rf_head           <= 2'd0;
            rf_tail           <= 2'd0;
            rf_cnt            <= 3'd0;
            trans_block_cnt   <= 2'd0;
            state             <= ST_IDLE;
            sck_o             <= 1'b0; // idle level will be forced later
            sck_int           <= 1'b0;
            half_cnt          <= 12'd0;
            bit_cnt           <= 3'd0;
            tx_shift          <= 8'h00;
            rx_shift          <= 8'h00;
            mosi_o            <= 1'b0;
        end else begin
            // -------------------------------------------------
            // Register writes
            // -------------------------------------------------
            if (wr_spcr) spcr_reg <= dat_i;
            if (wr_spor) spor_reg <= dat_i;
            if (wr_spsr) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end

            // -------------------------------------------------
            // Write to data register (push to write FIFO)
            // -------------------------------------------------
            push_wf = 1'b0;
            if (wr_spdr) begin
                if (spe) begin
                    if (!wf_full) begin
                        push_wf = 1'b1;
                        wcol    <= 1'b0; // no collision
                    end else begin
                        wcol    <= 1'b1; // collision
                        // FIFO contents left unspecified per spec
                    end
                end else begin
                    // when SPE = 0, writes are ignored
                    wcol <= wcol; // unchanged
                end
            end

            // -------------------------------------------------
            // FIFO write pointer updates
            // -------------------------------------------------
            if (push_wf) begin
                wf_mem[wf_tail] <= dat_i;
                wf_tail <= wf_tail + 2'd1;
                wf_cnt  <= wf_cnt + 3'd1;
            end

            // -------------------------------------------------
            // State machine next‑state logic
            // -------------------------------------------------
            // Default next state
            next_state = state;
            // Default counters
            toggle_edge = 1'b0;

            // Determine half‑period counter behaviour
            if (state == ST_IDLE) begin
                // When idle, keep SCK at CPOL
                sck_o   <= cpol;
                half_cnt <= half_period - 1'b1;
                if (spe && !wf_empty) begin
                    // Start a new transfer
                    next_state = ST_ACTIVE;
                    bit_cnt    <= 3'd0;
                    // Load tx_shift from write FIFO (pop)
                    tx_shift   <= wf_mem[wf_head];
                    // Pop FIFO
                    wf_head    <= wf_head + 2'd1;
                    wf_cnt     <= wf_cnt - 3'd1;
                    // MOSI pre‑load for CPHA=0 (must be valid before first leading edge)
                    if (!cpha) begin
                        mosi_o <= wf_mem[wf_head][7];
                    end
                end
            end else begin // ST_ACTIVE
                // Count down half period
                if (half_cnt == 12'd0) begin
                    toggle_edge = 1'b1;
                    // Generate new half‑period count
                    half_cnt   <= half_period - 1'b1;
                    // Toggle internal SCK
                    sck_int    <= ~sck_int;
                    // Determine leading / trailing edge
                    leading_edge = (sck_int != cpol); // after toggle new level not CPOL => leading
                    // -------------------------------------------------
                    // MOSI handling
                    // -------------------------------------------------
                    if (cpha) begin
                        // CPHA = 1 : MOSI changes on leading edge
                        if (leading_edge) begin
                            mosi_o <= tx_shift[7];
                        end
                    end else begin
                        // CPHA = 0 : MOSI changes on trailing edge
                        if (!leading_edge) begin
                            mosi_o <= tx_shift[7];
                        end
                    end

                    // -------------------------------------------------
                    // Shift registers (after MOSI has been presented)
                    // -------------------------------------------------
                    if (cpha) begin
                        if (leading_edge) begin
                            tx_shift <= {tx_shift[6:0], 1'b0};
                        end
                    end else begin
                        if (!leading_edge) begin
                            tx_shift <= {tx_shift[6:0], 1'b0};
                        end
                    end

                    // -------------------------------------------------
                    // MISO sampling
                    // -------------------------------------------------
                    if (cpha) begin
                        // Sample on trailing edge
                        if (!leading_edge) begin
                            rx_shift <= {rx_shift[6:0], miso_i};
                        end
                    end else begin
                        // Sample on leading edge
                        if (leading_edge) begin
                            rx_shift <= {rx_shift[6:0], miso_i};
                        end
                    end

                    // -------------------------------------------------
                    // Bit counter update (after trailing edge)
                    // -------------------------------------------------
                    if (!leading_edge) begin
                        bit_cnt <= bit_cnt + 3'd1;
                        if (bit_cnt == 3'd7) begin
                            // Transfer complete after this trailing edge
                            // Push received byte into read FIFO
                            if (!rf_full) begin
                                rf_mem[rf_tail] <= {rx_shift[6:0], miso_i}; // final bit already captured
                                rf_tail <= rf_tail + 2'd1;
                                rf_cnt  <= rf_cnt + 3'd1;
                            end
                            // Update SPIF block counter
                            if (trans_block_cnt == icnt) begin
                                spif            <= 1'b1;
                                trans_block_cnt <= 2'd0;
                            end else begin
                                trans_block_cnt <= trans_block_cnt + 2'd1;
                            end
                            // Return to IDLE (or start next transfer immediately)
                            next_state <= ST_IDLE;
                        end
                    end
                end else begin
                    half_cnt <= half_cnt - 12'd1;
                end
                // Output SCK (apply CPOL offset)
                sck_o <= sck_int;
            end

            // -------------------------------------------------
            // State register update
            // -------------------------------------------------
            state <= next_state;

            // -------------------------------------------------
            // When SPE cleared, reset core state
            // -------------------------------------------------
            if (!spe) begin
                state           <= ST_IDLE;
                sck_o           <= cpol;
                sck_int         <= cpol;
                half_cnt        <= half_period - 1'b1;
                bit_cnt         <= 3'd0;
                spif            <= 1'b0;
                wcol            <= 1'b0;
                wf_head         <= 2'd0;
                wf_tail         <= 2'd0;
                wf_cnt          <= 3'd0;
                rf_head         <= 2'd0;
                rf_tail         <= 2'd0;
                rf_cnt          <= 3'd0;
                trans_block_cnt <= 2'd0;
                mosi_o          <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------
    // Interrupt output (may be delayed by one cycle)
    // -------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            inta_o <= 1'b0;
        else
            inta_o <= spif & spi_e;
    end

    // -------------------------------------------------------------
    // Ensure SCK idle level matches CPOL when core disabled
    // -------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            sck_o <= 1'b0;
        else if (!spe)
            sck_o <= cpol;
    end

endmodule
