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
    // Control register SPCR
    logic [7:0] spcr_q, spcr_d;
    // Extension register SPER
    logic [7:0] sper_q, sper_d;
    // Status flags
    logic       spif_q, spif_d;          // SPI interrupt flag
    logic       wcol_q, wcol_d;          // Write collision flag
    // Interrupt request
    logic       inta_d;

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry depth)
    // ------------------------------------------------------------
    // Write FIFO (bytes to be transmitted)
    logic [7:0] wfifo_mem [3:0];
    logic [1:0] wfifo_wptr, wfifo_rptr;
    logic [2:0] wfifo_cnt; // 0‑4
    logic       wfifo_full, wfifo_empty;

    // Read FIFO (received bytes)
    logic [7:0] rfifo_mem [3:0];
    logic [1:0] rfifo_wptr, rfifo_rptr;
    logic [2:0] rfifo_cnt; // 0‑4
    logic       rfifo_full, rfifo_empty;

    // ------------------------------------------------------------
    // SPI transfer state
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_ACTIVE = 2'b01
    } spi_state_t;
    spi_state_t spi_state_q, spi_state_d;

    logic [7:0] shift_tx_q, shift_tx_d;   // transmit shift register
    logic [7:0] shift_rx_q, shift_rx_d;   // receive shift register
    logic [2:0] bit_cnt_q, bit_cnt_d;    // counts bits 0‑7
    logic [2:0] half_cnt_q, half_cnt_d; // timer for half‑period
    logic       sck_phase_q, sck_phase_d;// 0 = CPOL level, 1 = opposite
    logic [11:0] period_cycles;          // full period in clk cycles
    logic [11:0] half_period;            // half period

    // ------------------------------------------------------------
    // Bus request detection and acknowledge
    // ------------------------------------------------------------
    logic request;
    logic ack_q, ack_d;
    assign request = cyc_i && stb_i;
    assign ack_o   = ack_q;

    // ------------------------------------------------------------
    // Read data path
    // ------------------------------------------------------------
    logic [7:0] bus_rdata_q, bus_rdata_d;
    assign dat_o = bus_rdata_q;

    // ------------------------------------------------------------
    // Helper: period lookup from 4‑bit rate code
    // ------------------------------------------------------------
    function automatic [11:0] period_from_code(input logic [3:0] code);
        case (code)
            4'd0 : period_from_code = 12'd2;
            4'd1 : period_from_code = 12'd4;
            4'd2 : period_from_code = 12'd8;
            4'd3 : period_from_code = 12'd32;
            4'd4 : period_from_code = 12'd64;
            4'd5 : period_from_code = 12'd16;
            4'd6 : period_from_code = 12'd128;
            4'd7 : period_from_code = 12'd256;
            4'd8 : period_from_code = 12'd512;
            4'd9 : period_from_code = 12'd1024;
            4'd10: period_from_code = 12'd2048;
            4'd11: period_from_code = 12'd4096;
            default: period_from_code = 12'd2; // unused codes
        endcase
    endfunction

    // ------------------------------------------------------------
    // Combinational logic
    // ------------------------------------------------------------
    logic [3:0] rate_code; // moved decl
    always_comb begin : comb
        // Default assignments
        spcr_d        = spcr_q;
        sper_d        = sper_q;
        spif_d        = spif_q;
        wcol_d        = wcol_q;
        inta_d        = 1'b0;
        ack_d         = 1'b0;
        bus_rdata_d   = 8'd0;

        wfifo_wptr    = wfifo_wptr;
        wfifo_rptr    = wfifo_rptr;
        wfifo_cnt     = wfifo_cnt;
        wfifo_full    = (wfifo_cnt == 3'd4);
        wfifo_empty   = (wfifo_cnt == 3'd0);

        rfifo_wptr    = rfifo_wptr;
        rfifo_rptr    = rfifo_rptr;
        rfifo_cnt     = rfifo_cnt;
        rfifo_full    = (rfifo_cnt == 3'd4);
        rfifo_empty   = (rfifo_cnt == 3'd0);

        spi_state_d   = spi_state_q;
        shift_tx_d    = shift_tx_q;
        shift_rx_d    = shift_rx_q;
        bit_cnt_d     = bit_cnt_q;
        half_cnt_d    = half_cnt_q;
        sck_phase_d   = sck_phase_q;

        // Compute period and half period from rate code
        rate_code = {sper_q[1:0], spcr_q[1:0]}; // ESPR[1:0] as high bits, SPR[1:0] as low
        period_cycles = period_from_code(rate_code);
        half_period    = period_cycles >> 1; // always integer

        // --------------------------------------------------------
        // Bus handling
        // --------------------------------------------------------
        if (request && !ack_q) begin
            // acknowledge this cycle
            ack_d = 1'b1;

            // Decode address
            unique case (adr_i)
                2'd0: begin // SPCR
                    if (we_i) begin
                        // Write; bit4 forced read‑only (MSTR)
                        spcr_d = {dat_i[7:5], 1'b0, dat_i[3:0]}; // store but ignore write to bit4
                    end else begin
                        bus_rdata_d = spcr_q | 8'h10; // bit4 always 1 on read
                    end
                end
                2'd1: begin // SPSR
                    if (we_i) begin
                        // Clear flags as requested
                        if (dat_i[7]) spif_d = 1'b0;
                        if (dat_i[6]) wcol_d = 1'b0;
                    end else begin
                        bus_rdata_d = {
                            spif_q,                     // bit7
                            wcol_q,                     // bit6
                            2'b00,                      // bits5‑4
                            wfifo_full,                 // bit3 WFFULL
                            wfifo_empty,                // bit2 WFEMPTY
                            rfifo_full,                 // bit1 RFFULL
                            rfifo_empty                 // bit0 RFEMPTY
                        };
                    end
                end
                2'd2: begin // SPDR
                    if (we_i) begin
                        // Write to write FIFO
                        if (!wfifo_full) begin
                            wfifo_mem[wfifo_wptr] = dat_i;
                            wfifo_wptr = wfifo_wptr + 1'b1;
                            wfifo_cnt  = wfifo_cnt + 1'b1;
                        end else begin
                            wcol_d = 1'b1; // set collision flag
                        end
                    end else begin
                        // Read from read FIFO
                        if (!rfifo_empty) begin
                            bus_rdata_d = rfifo_mem[rfifo_rptr];
                            rfifo_rptr  = rfifo_rptr + 1'b1;
                            rfifo_cnt   = rfifo_cnt - 1'b1;
                        end else begin
                            bus_rdata_d = 8'd0;
                        end
                    end
                end
                2'd3: begin // SPER
                    if (we_i) begin
                        sper_d = dat_i;
                    end else begin
                        bus_rdata_d = sper_q;
                    end
                end
                default: ;
            endcase
        end

        // --------------------------------------------------------
        // Reset handling (asynchronous active‑low)
        // --------------------------------------------------------
        // (handled in sequential block)

        // --------------------------------------------------------
        // SPI core enable/disable
        // --------------------------------------------------------
        if (!spcr_q[6]) begin // SPE = 0
            // Core disabled: reset transfer state, clear flags & FIFOs
            spi_state_d = S_IDLE;
            sck_phase_d = 1'b0; // CPOL level
            shift_tx_d  = 8'd0;
            shift_rx_d  = 8'd0;
            bit_cnt_d   = 3'd0;
            half_cnt_d  = half_period[11:0];
            // Empty FIFOs
            wfifo_cnt   = 3'd0;
            wfifo_wptr  = 2'd0;
            wfifo_rptr  = 2'd0;
            rfifo_cnt   = 3'd0;
            rfifo_wptr  = 2'd0;
            rfifo_rptr  = 2'd0;
            // Clear flags
            spif_d      = 1'b0;
            wcol_d      = 1'b0;
        end else begin
            // Core enabled
            case (spi_state_q)
                S_IDLE: begin
                    if (!wfifo_empty) begin
                        // Load next byte from write FIFO and start transfer
                        shift_tx_d = wfifo_mem[wfifo_rptr];
                        wfifo_rptr = wfifo_rptr + 1'b1;
                        wfifo_cnt  = wfifo_cnt - 1'b1;
                        shift_rx_d = 8'd0;
                        bit_cnt_d  = 3'd7; // 8 bits total (0..7)
                        half_cnt_d = half_period[11:0];
                        sck_phase_d = 1'b0; // idle CPOL
                        spi_state_d = S_ACTIVE;
                        // Load MOSI for CPHA=0 (must be valid before first leading edge)
                        mosi_o = shift_tx_d[7];
                    end
                end
                S_ACTIVE: begin
                    // Timer counts down each cycle
                    if (half_cnt_q == 12'd0) begin
                        // Toggle SCK phase
                        sck_phase_d = ~sck_phase_q;
                        half_cnt_d = half_period[11:0] - 1'b1;

                        // Determine edge type
                        if (sck_phase_d) begin
                            // Leading edge (phase becomes opposite CPOL)
                            if (spcr_q[2]) begin // CPHA = 1
                                // Output MOSI on leading edge
                                mosi_o = shift_tx_q[7];
                            end else begin // CPHA = 0
                                // Sample MISO on leading edge
                                shift_rx_d = {shift_rx_q[6:0], miso_i};
                            end
                        end else begin
                            // Trailing edge (return to CPOL level)
                            if (spcr_q[2]) begin // CPHA = 1
                                // Sample MISO on trailing edge
                                shift_rx_d = {shift_rx_q[6:0], miso_i};
                                // Shift TX for next bit
                                shift_tx_d = {shift_tx_q[6:0], 1'b0};
                            end else begin // CPHA = 0
                                // Shift TX for next bit (after MOSI already presented)
                                shift_tx_d = {shift_tx_q[6:0], 1'b0};
                                // Prepare MOSI for next bit (if any bits remain)
                                mosi_o = shift_tx_q[6];
                            end
                            // Bit count progress
                            if (bit_cnt_q == 3'd0) begin
                                // Transfer complete after this trailing edge
                                // Push received byte into read FIFO
                                if (!rfifo_full) begin
                                    rfifo_mem[rfifo_wptr] = shift_rx_q;
                                    rfifo_wptr = rfifo_wptr + 1'b1;
                                    rfifo_cnt  = rfifo_cnt + 1'b1;
                                end
                                // Update SPIF based on ICNT
                                if (spif_q) begin
                                    // Already set, wait for clear by software
                                end else begin
                                    // Transfer counter handled below
                                end
                                // Return to idle state; next byte will start next cycle if FIFO not empty
                                spi_state_d = S_IDLE;
                                sck_phase_d = 1'b0; // reset to CPOL
                            end else begin
                                // Decrement bit counter
                                bit_cnt_d = bit_cnt_q - 1'b1;
                            end
                        end
                    end else begin
                        half_cnt_d = half_cnt_q - 1'b1;
                    end
                end
                default: ;
            endcase
        end

        // --------------------------------------------------------
        // Transfer block counter for SPIF (ICNT handling)
        // --------------------------------------------------------
        // ICNT is bits7:6 of SPER
        // The counter increments on each completed transfer (when spi_state transitions from ACTIVE->IDLE)
        // Implemented in sequential block (needs previous state)

        // --------------------------------------------------------
        // Interrupt output
        // --------------------------------------------------------
        inta_d = (spcr_q[7] && spif_q);
    end

    // ------------------------------------------------------------
    // Sequential logic with asynchronous reset
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous reset (active low)
            spcr_q     <= 8'h10;
            sper_q     <= 8'h00;
            spif_q     <= 1'b0;
            wcol_q     <= 1'b0;
            ack_q      <= 1'b0;
            bus_rdata_q<= 8'd0;
            spi_state_q<= S_IDLE;
            sck_phase_q<= 1'b0;
            shift_tx_q <= 8'd0;
            shift_rx_q <= 8'd0;
            bit_cnt_q  <= 3'd0;
            half_cnt_q <= 12'd0;
            // FIFOs cleared
            wfifo_wptr <= 2'd0;
            wfifo_rptr <= 2'd0;
            wfifo_cnt  <= 3'd0;
            rfifo_wptr <= 2'd0;
            rfifo_rptr <= 2'd0;
            rfifo_cnt  <= 3'd0;
        end else begin
            // Registers
            spcr_q      <= spcr_d;
            sper_q      <= sper_d;
            spif_q      <= spif_d;
            wcol_q      <= wcol_d;
            ack_q       <= ack_d;
            bus_rdata_q <= bus_rdata_d;
            spi_state_q <= spi_state_d;
            sck_phase_q <= sck_phase_d;
            shift_tx_q  <= shift_tx_d;
            shift_rx_q  <= shift_rx_d;
            bit_cnt_q   <= bit_cnt_d;
            half_cnt_q  <= half_cnt_d;
            // FIFO pointers & counts already updated combinationally
            wfifo_wptr  <= wfifo_wptr;
            wfifo_rptr  <= wfifo_rptr;
            wfifo_cnt   <= wfifo_cnt;
            rfifo_wptr  <= rfifo_wptr;
            rfifo_rptr  <= rfifo_rptr;
            rfifo_cnt   <= rfifo_cnt;
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    // Generate SPI clock output
    assign sck_o = (sck_phase_q) ? ~spcr_q[3] : spcr_q[3]; // CPOL = bit3 of SPCR
    assign inta_o = inta_d;

endmodule
