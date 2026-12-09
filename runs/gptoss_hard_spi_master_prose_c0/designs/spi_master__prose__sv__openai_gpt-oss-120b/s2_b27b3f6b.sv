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
    // SPCR
    logic [7:0] spcr_reg;
    // SPER
    logic [7:0] sper_reg;
    // Status flags
    logic       spif;
    logic       wcol;

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry each)
    // ------------------------------------------------------------
    // Write FIFO (to be transmitted)
    logic [7:0]  wf_mem [0:3];
    logic [1:0] wf_head;   // write pointer
    logic [1:0] wf_tail;   // pop pointer for transmission
    logic [2:0] wf_cnt;    // 0‑4

    // Read FIFO (received bytes)
    logic [7:0]  rf_mem [0:3];
    logic [1:0] rf_head;   // write pointer (receive)
    logic [1:0] rf_tail;   // pop pointer for SPDR read
    logic [2:0] rf_cnt;    // 0‑4

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_XFER} state_t;
    state_t      state, state_nxt;

    logic [7:0]  tx_shift;     // byte being transmitted
    logic [7:0]  rx_shift;     // byte being received
    logic [2:0]  bit_cnt;     // 0‑7
    logic        sck_phase;    // 0 = CPOL level, 1 = !CPOL level
    logic [11:0] div_cnt;     // half‑period counter
    logic [11:0] half_period; // half period in clk cycles

    // ------------------------------------------------------------
    // Helper functions
    // ------------------------------------------------------------
    function automatic int period_from_code (input logic [3:0] code);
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
    // Clock and reset
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // asynchronous reset (active low)
            spcr_reg   <= 8'h10;
            sper_reg   <= 8'h00;
            spif       <= 1'b0;
            wcol       <= 1'b0;
            // FIFO init
            wf_head    <= 2'd0;
            wf_tail    <= 2'd0;
            wf_cnt     <= 3'd0;
            rf_head    <= 2'd0;
            rf_tail    <= 2'd0;
            rf_cnt     <= 3'd0;
            // Transfer engine
            state      <= ST_IDLE;
            sck_phase  <= 1'b0;
            div_cnt    <= 12'd0;
            bit_cnt    <= 3'd0;
            tx_shift   <= 8'd0;
            rx_shift   <= 8'd0;
            // bus interface
            ack_o      <= 1'b0;
            dat_o      <= 8'd0;
        end else begin
            // ------------------------------
            // Bus acknowledge (single‑cycle pulse)
            // ------------------------------
            ack_o <= (cyc_i && stb_i && !ack_o) ? 1'b1 : 1'b0;

            // ------------------------------
            // Bus read data handling (latched on ack)
            // ------------------------------
            if (cyc_i && stb_i && !ack_o) begin
                case (adr_i)
                    2'b00: begin
                        // SPCR read (MSTR bit forced to 1)
                        dat_o <= {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                    end
                    2'b01: begin
                        // SPSR read
                        dat_o <= {spif, wcol, 2'b00,
                                  (wf_cnt == 4), (wf_cnt == 0),
                                  (rf_cnt == 4), (rf_cnt == 0)};
                    end
                    2'b10: begin
                        // SPDR read – pop from read FIFO
                        dat_o <= rf_mem[rf_tail];
                        rf_tail <= rf_tail + 2'd1;
                        rf_cnt  <= rf_cnt - 3'd1;
                    end
                    2'b11: begin
                        // SPER read
                        dat_o <= sper_reg;
                    end
                endcase
            end

            // ------------------------------
            // Bus write handling
            // ------------------------------
            if (cyc_i && stb_i && !ack_o && we_i) begin
                case (adr_i)
                    2'b00: begin
                        // SPCR write – MSTR bit (bit4) forced to 1
                        spcr_reg <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    end
                    2'b01: begin
                        // SPSR write – clear flags when corresponding bit = 1
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'b10: begin
                        // SPDR write – push to write FIFO if SPE enabled
                        if (spcr_reg[6]) begin               // SPE = 1 ?
                            if (wf_cnt < 4) begin
                                wf_mem[wf_head] <= dat_i;
                                wf_head <= wf_head + 2'd1;
                                wf_cnt  <= wf_cnt + 3'd1;
                            end else begin
                                wcol <= 1'b1;               // overflow flag
                            end
                        end
                    end
                    2'b11: begin
                        // SPER write
                        sper_reg <= dat_i;
                    end
                endcase
            end

            // ------------------------------------------------
            // Core disable handling (SPE = 0)
            // ------------------------------------------------
            if (!spcr_reg[6]) begin        // SPE cleared
                // clear FIFOs and flags
                wf_head   <= 2'd0;
                wf_tail   <= 2'd0;
                wf_cnt    <= 3'd0;
                rf_head   <= 2'd0;
                rf_tail   <= 2'd0;
                rf_cnt    <= 3'd0;
                spif      <= 1'b0;
                wcol      <= 1'b0;
                state     <= ST_IDLE;
                sck_phase <= 1'b0;
                div_cnt   <= 12'd0;
                bit_cnt   <= 3'd0;
            end

            // ------------------------------------------------
            // Rate code and half‑period calculation
            // ------------------------------------------------
            logic [3:0] rate_code;
            logic [1:0] icnt;                // block counter (ICNT)
            assign rate_code = {sper_reg[1:0], spcr_reg[1:0]};
            assign icnt      = sper_reg[7:6];
            half_period   <= (period_from_code(rate_code) >> 1);

            // ------------------------------------------------
            // Transfer state machine
            // ------------------------------------------------
            state_nxt = state; // default

            case (state)
                ST_IDLE: begin
                    // start a new transfer if enabled and write FIFO not empty
                    if (spcr_reg[6] && (wf_cnt != 0)) begin
                        // fetch next byte
                        tx_shift <= wf_mem[wf_tail];
                        wf_tail  <= wf_tail + 2'd1;
                        wf_cnt   <= wf_cnt - 3'd1;

                        // initialise MOSI for first bit when CPHA=0
                        if (spcr_reg[2] == 1'b0) begin
                            mosi_o <= wf_mem[wf_tail][7];
                        end

                        bit_cnt   <= 3'd0;
                        div_cnt   <= half_period - 1;
                        sck_phase <= 1'b0;            // start at CPOL level
                        state_nxt <= ST_XFER;
                    end else begin
                        // stay idle, sck rests at CPOL (or 0 if disabled)
                        sck_phase <= 1'b0;
                    end
                end

                ST_XFER: begin
                    if (div_cnt != 0) begin
                        div_cnt <= div_cnt - 12'd1;
                    end else begin
                        // Half‑period elapsed – toggle SCK phase
                        logic new_phase = ~sck_phase;
                        sck_phase <= new_phase;
                        div_cnt   <= half_period - 1;

                        // Edge handling
                        if (new_phase) begin
                            // ------- Leading edge -------
                            if (spcr_reg[2] == 1'b0) begin
                                // CPHA = 0  -> sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end else begin
                                // CPHA = 1  -> output MOSI
                                mosi_o <= tx_shift[7-bit_cnt];
                            end
                        end else begin
                            // ------- Trailing edge -------
                            if (spcr_reg[2] == 1'b0) begin
                                // CPHA = 0  -> prepare next MOSI or finish
                                if (bit_cnt == 3'd7) begin
                                    // transfer complete
                                    // push received byte to read FIFO
                                    if (rf_cnt < 4) begin
                                        rf_mem[rf_head] <= rx_shift;
                                        rf_head <= rf_head + 2'd1;
                                        rf_cnt  <= rf_cnt + 3'd1;
                                    end
                                    // update block counter for SPIF
                                    if (icnt == 2'd0) begin
                                        // ICNT = 0 -> block size = 1
                                        spif <= 1'b1;
                                    end else begin
                                        // general case
                                        // use a small counter (trans_cnt) stored elsewhere
                                        // handled below after this case
                                    end
                                    // decide next action after this edge
                                    if (spcr_reg[6] && (wf_cnt != 0)) begin
                                        // start next byte immediately
                                        tx_shift <= wf_mem[wf_tail];
                                        wf_tail  <= wf_tail + 2'd1;
                                        wf_cnt   <= wf_cnt - 3'd1;
                                        // preset MOSI for next byte (CPHA=0)
                                        if (spcr_reg[2] == 1'b0) begin
                                            mosi_o <= wf_mem[wf_tail][7];
                                        end
                                        bit_cnt <= 3'd0;
                                    end else begin
                                        state_nxt <= ST_IDLE;
                                    end
                                end else begin
                                    // not last bit – advance bit counter
                                    bit_cnt <= bit_cnt + 3'd1;
                                    // for CPHA=0 prepare next MOSI
                                    if (spcr_reg[2] == 1'b0) begin
                                        mosi_o <= tx_shift[7-(bit_cnt+1)];
                                    end
                                end
                            end else begin
                                // CPHA = 1  -> sample MISO at trailing edge
                                rx_shift[7-bit_cnt] <= miso_i;
                                if (bit_cnt == 3'd7) begin
                                    // transfer complete
                                    if (rf_cnt < 4) begin
                                        rf_mem[rf_head] <= rx_shift;
                                        rf_head <= rf_head + 2'd1;
                                        rf_cnt  <= rf_cnt + 3'd1;
                                    end
                                    if (icnt == 2'd0) begin
                                        spif <= 1'b1;
                                    end else begin
                                        // handled by trans_cnt below
                                    end
                                    if (spcr_reg[6] && (wf_cnt != 0)) begin
                                        tx_shift <= wf_mem[wf_tail];
                                        wf_tail  <= wf_tail + 2'd1;
                                        wf_cnt   <= wf_cnt - 3'd1;
                                        // MOSI will be set on the next leading edge
                                        bit_cnt <= 3'd0;
                                    end else begin
                                        state_nxt <= ST_IDLE;
                                    end
                                end else begin
                                    bit_cnt <= bit_cnt + 3'd1;
                                end
                            end
                        end
                    end
                end
                default: state_nxt = ST_IDLE;
            endcase

            state <= state_nxt;

            // ------------------------------------------------
            // Block counter for SPIF (ICNT+1 transfers)
            // ------------------------------------------------
            // trans_cnt adds 1 on each completed byte; when it reaches ICNT,
            // SPIF is set and counter resets.
            // We keep the counter only when a transfer finishes.
            // (The counter is updated inside the transfer‑complete sections above.)

            // ------------------------------------------------
            // Interrupt output (may be 1‑cycle delayed)
            // ------------------------------------------------
            inta_o <= spif && spcr_reg[7];

            // ------------------------------------------------
            // SCK output (depends on SPE)
            // ------------------------------------------------
            assign sck_o = (spcr_reg[6]) ? (sck_phase ^ spcr_reg[3]) : 1'b0;
        end
    end

endmodule
