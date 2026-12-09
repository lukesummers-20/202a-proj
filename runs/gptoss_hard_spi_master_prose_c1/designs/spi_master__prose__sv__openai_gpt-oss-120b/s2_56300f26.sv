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
    // Status flags stored in registers
    logic       spif_reg;   // SPIF
    logic       wcol_reg;   // WCOL

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry)
    // ------------------------------------------------------------
    // Write FIFO (bytes to be transmitted)
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_rptr, wf_wptr;
    logic [2:0] wf_cnt;                     // 0‑4

    // Read FIFO (received bytes)
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_rptr, rf_wptr;
    logic [2:0] rf_cnt;                     // 0‑4

    // ------------------------------------------------------------
    // Transfer engine signals
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ACTIVE
    } state_t;

    state_t      state, nxt_state;

    // shift registers
    logic [7:0]  tx_shift, rx_shift;
    logic [2:0]  bit_cnt;                 // counts 7..0

    // SPI clock generation
    logic [12:0] half_period;              // max 2048
    logic [12:0] clk_cnt;                  // counts down to 0
    logic        sck_reg;                  // current sck level
    logic        toggle_edge;              // true when a toggle occurs this cycle
    logic        leading_edge;              // true when the toggle is a leading edge

    // Misc
    logic        cpol, cpha;
    logic [1:0]  spr, espr;
    logic [3:0]  rate_code;
    logic [1:0]  icnt;                     // from SPER[7:6]
    logic [1:0]  trans_block_cnt;          // counts transfers in current block (0..icnt)
    logic        spe, spie;

    // ------------------------------------------------------------
    // Bus acknowledge generation (single‑cycle pulse on new access)
    // ------------------------------------------------------------
    logic prev_cyc_stb;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            prev_cyc_stb <= 1'b0;
            ack_o        <= 1'b0;
        end else begin
            prev_cyc_stb <= cyc_i && stb_i;
            ack_o        <= (cyc_i && stb_i && !prev_cyc_stb);
        end
    end

    // ------------------------------------------------------------
    // Register reset / write handling
    // ------------------------------------------------------------
    // async reset (active low)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // registers
            spcr_reg   <= 8'h10;            // bit4 (MSTR) = 1, rest 0
            sper_reg   <= 8'h00;
            spif_reg   <= 1'b0;
            wcol_reg   <= 1'b0;
            // FIFOs
            wf_rptr    <= 2'd0;
            wf_wptr    <= 2'd0;
            wf_cnt     <= 3'd0;
            rf_rptr    <= 2'd0;
            rf_wptr    <= 2'd0;
            rf_cnt     <= 3'd0;
            // transfer engine
            state      <= ST_IDLE;
            sck_reg    <= 1'b0;
            clk_cnt    <= 13'd0;
            toggle_edge<= 1'b0;
            leading_edge<=1'b0;
            tx_shift   <= 8'd0;
            rx_shift   <= 8'd0;
            bit_cnt    <= 3'd0;
            trans_block_cnt <= 2'd0;
        end else begin
            // ----------------------------------------------------------------
            // Bus write operations (executed when ack_o && we_i)
            // ----------------------------------------------------------------
            if (ack_o && we_i) begin
                unique case (adr_i)
                    2'b00: begin // SPCR
                        spcr_reg[7] <= dat_i[7];           // SPIE
                        spcr_reg[6] <= dat_i[6];           // SPE
                        spcr_reg[5] <= dat_i[5];           // reserved
                        spcr_reg[4] <= 1'b1;               // MSTR forced to 1
                        spcr_reg[3] <= dat_i[3];           // CPOL
                        spcr_reg[2] <= dat_i[2];           // CPHA
                        spcr_reg[1:0] <= dat_i[1:0];       // SPR
                    end
                    2'b01: begin // SPSR – clear bits
                        if (dat_i[7]) spif_reg <= 1'b0;
                        if (dat_i[6]) wcol_reg <= 1'b0;
                    end
                    2'b10: begin // SPDR – write to write FIFO
                        if (spcr_reg[6]) begin            // only when SPE = 1
                            if (wf_cnt != 3'd4) begin
                                wf_mem[wf_wptr] <= dat_i;
                                wf_wptr          <= wf_wptr + 1;
                                wf_cnt           <= wf_cnt + 1;
                            end else begin
                                wcol_reg        <= 1'b1; // FIFO full
                            end
                        end
                    end
                    2'b11: begin // SPER
                        sper_reg <= dat_i;
                    end
                endcase
            end

            // ----------------------------------------------------------------
            // Bus read operations (dat_o combinational, FIFO pop on read)
            // ----------------------------------------------------------------
            // dat_o is driven later (see always_comb)

            // ----------------------------------------------------------------
            // SPE de‑assert handling – clear FIFOs and abort transfer
            // ----------------------------------------------------------------
            if (!spcr_reg[6]) begin               // SPE = 0
                // clear FIFOs
                wf_rptr        <= 2'd0;
                wf_wptr        <= 2'd0;
                wf_cnt         <= 3'd0;
                rf_rptr        <= 2'd0;
                rf_wptr        <= 2'd0;
                rf_cnt         <= 3'd0;
                // abort transfer engine
                state          <= ST_IDLE;
                sck_reg        <= 1'b0;            // spec: sck_o = 0 when disabled
                clk_cnt        <= 13'd0;
                toggle_edge    <= 1'b0;
                leading_edge   <= 1'b0;
                spif_reg       <= 1'b0;
                trans_block_cnt<= 2'd0;
            end

            // ----------------------------------------------------------------
            // Transfer engine state updates
            // ----------------------------------------------------------------
            // Extract control bits for convenience
            cpol   = spcr_reg[3];
            cpha   = spcr_reg[2];
            spr    = spcr_reg[1:0];
            espr   = sper_reg[1:0];
            rate_code = {espr, spr};
            icnt   = sper_reg[7:6];
            spe    = spcr_reg[6];
            spie   = spcr_reg[7];

            // compute half period (function defined later)
            half_period = get_half_period(rate_code);

            // State machine
            nxt_state = state;
            toggle_edge = 1'b0;
            leading_edge = 1'b0;

            case (state)
                ST_IDLE: begin
                    if (spe && (wf_cnt != 3'd0)) begin
                        // load next byte from write FIFO
                        tx_shift   <= wf_mem[wf_rptr];
                        wf_rptr    <= wf_rptr + 1;
                        wf_cnt     <= wf_cnt - 1;
                        bit_cnt    <= 3'd7;
                        // initialise SCK
                        sck_reg    <= cpol;               // idle level
                        clk_cnt    <= half_period - 1;
                        nxt_state  <= ST_ACTIVE;
                    end
                end
                ST_ACTIVE: begin
                    // countdown clock cycles for half‑period
                    if (clk_cnt == 13'd0) begin
                        // toggle SCK
                        sck_reg       <= ~sck_reg;
                        clk_cnt       <= half_period - 1;
                        toggle_edge   <= 1'b1;
                        leading_edge  <= (sck_reg == cpol); // before toggle we were at CPOL
                    end else begin
                        clk_cnt <= clk_cnt - 1;
                    end

                    // Edge handling (executed only when a toggle occurs)
                    if (toggle_edge) begin
                        // --------------------------------------------------------
                        // Sample / drive MOSI / MISO according to CPHA
                        // --------------------------------------------------------
                        if (leading_edge) begin
                            // Leading edge
                            if (cpha == 1'b0) begin
                                // Sample MISO
                                rx_shift[bit_cnt] <= miso_i;
                            end else begin
                                // Output MOSI
                                mosi_o <= tx_shift[bit_cnt];
                            end
                        end else begin
                            // Trailing edge
                            if (cpha == 1'b0) begin
                                // Output MOSI
                                mosi_o <= tx_shift[bit_cnt];
                            end else begin
                                // Sample MISO
                                rx_shift[bit_cnt] <= miso_i;
                            end
                            // After trailing edge, move to next bit
                            if (bit_cnt == 3'd0) begin
                                // Byte complete
                                // Push received byte to read FIFO (if space – host guarantees)
                                if (rf_cnt != 3'd4) begin
                                    rf_mem[rf_wptr] <= rx_shift;
                                    rf_wptr          <= rf_wptr + 1;
                                    rf_cnt           <= rf_cnt + 1;
                                end
                                // Update SPIF block counter
                                if (trans_block_cnt == icnt) begin
                                    spif_reg            <= 1'b1; // set flag
                                    trans_block_cnt    <= 2'd0;
                                end else begin
                                    trans_block_cnt    <= trans_block_cnt + 1;
                                end
                                // Decide next action: start next byte or go idle
                                if (spe && (wf_cnt != 3'd0)) begin
                                    // start next byte immediately
                                    tx_shift   <= wf_mem[wf_rptr];
                                    wf_rptr    <= wf_rptr + 1;
                                    wf_cnt     <= wf_cnt - 1;
                                    bit_cnt    <= 3'd7;
                                    // sck_reg already at CPOL after trailing edge (even number of toggles)
                                    // clk_cnt already set for next half period
                                end else begin
                                    // No more data – go idle, keep sck at CPOL
                                    nxt_state  <= ST_IDLE;
                                end
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                end
                default: nxt_state = ST_IDLE;
            endcase

            // Commit state
            state <= nxt_state;

            // Output SCK (when core disabled force to 0)
            if (!spe) begin
                sck_o <= 1'b0;
            end else begin
                sck_o <= sck_reg;
            end

            // Default MOSI when idle (doesn't matter)
            if (state == ST_IDLE) begin
                mosi_o <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Function: map 4‑bit rate code to half‑period cycles
    // ------------------------------------------------------------
    function automatic logic [12:0] get_half_period (input [3:0] code);
        logic [12:0] period;
        begin
            unique case (code)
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
            get_half_period = period >> 1; // half‑period
        end
    endfunction

    // ------------------------------------------------------------
    // Read data path (combinational)
    // ------------------------------------------------------------
    always_comb begin
        dat_o = 8'd0;
        unique case (adr_i)
            2'b00: dat_o = spcr_reg;                     // SPCR
            2'b01: begin                                 // SPSR – synthesize status bits
                dat_o[7] = spif_reg;                     // SPIF
                dat_o[6] = wcol_reg;                     // WCOL
                dat_o[5] = 1'b0;
                dat_o[4] = 1'b0;
                dat_o[3] = (wf_cnt == 3'd4) ? 1'b1 : 1'b0; // WFFULL
                dat_o[2] = (wf_cnt == 3'd0) ? 1'b1 : 1'b0; // WFEMPTY
                dat_o[1] = (rf_cnt == 3'd4) ? 1'b1 : 1'b0; // RFFULL
                dat_o[0] = (rf_cnt == 3'd0) ? 1'b1 : 1'b0; // RFEMPTY
            end
            2'b10: begin                                 // SPDR read
                if (rf_cnt != 3'd0) begin
                    dat_o = rf_mem[rf_rptr];
                end else begin
                    dat_o = 8'd0;
                end
            end
            2'b11: dat_o = sper_reg;                     // SPER
            default: dat_o = 8'd0;
        endcase
    end

    // ------------------------------------------------------------
    // Pop read FIFO on successful read of SPDR (when ack_o && !we_i && addr==2)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Nothing – already cleared above
        end else begin
            if (ack_o && !we_i && adr_i == 2'b10) begin
                if (rf_cnt != 3'd0) begin
                    rf_rptr <= rf_rptr + 1;
                    rf_cnt  <= rf_cnt - 1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Interrupt output (may be delayed by one cycle)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif_reg && spcr_reg[7];
        end
    end

endmodule
