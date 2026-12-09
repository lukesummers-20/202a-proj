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
    logic [7:0] spcr;                 // control register
    logic [7:0] sper;                 // extension register
    logic       spif;                 // interrupt flag
    logic       wcol;                 // write collision flag

    // --------------------------------------------------------------------
    // FIFO definitions (depth = 4)
    // --------------------------------------------------------------------
    logic [7:0] write_fifo [0:3];
    logic [1:0] w_wr_ptr, w_rd_ptr;
    logic [2:0] w_cnt;               // 0..4

    logic [7:0] read_fifo  [0:3];
    logic [1:0] r_wr_ptr, r_rd_ptr;
    logic [2:0] r_cnt;               // 0..4

    // --------------------------------------------------------------------
    // Transfer engine signals
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE  = 2'b00,
        ACTIVE= 2'b01
    } state_t;
    state_t    state, next_state;

    logic [7:0] shift_out, shift_in;
    logic [2:0] bit_cnt, next_bit_cnt;
    logic [15:0] period, half_period;
    logic [15:0] half_cnt, next_half_cnt;
    logic        sck_phase, next_sck_phase; // 0 = idle level, 1 = opposite
    logic        edge_tick;

    // block counter for SPIF generation
    logic [1:0] block_cnt, next_block_cnt;

    // --------------------------------------------------------------------
    // Bus interface registers
    // --------------------------------------------------------------------
    logic ack_reg, ack_next;
    logic [7:0] bus_dat_out, bus_dat_next;

    // --------------------------------------------------------------------
    // Function: period from 4‑bit code
    // --------------------------------------------------------------------
    function automatic logic [15:0] period_from_code (input logic [3:0] code);
        case (code)
            4'b0000: period_from_code = 16'd2;
            4'b0001: period_from_code = 16'd4;
            4'b0010: period_from_code = 16'd8;
            4'b0011: period_from_code = 16'd32;
            4'b0100: period_from_code = 16'd64;
            4'b0101: period_from_code = 16'd16;
            4'b0110: period_from_code = 16'd128;
            4'b0111: period_from_code = 16'd256;
            4'b1000: period_from_code = 16'd512;
            4'b1001: period_from_code = 16'd1024;
            4'b1010: period_from_code = 16'd2048;
            4'b1011: period_from_code = 16'd4096;
            default: period_from_code = 16'd2;
        endcase
    endfunction

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign ack_o   = ack_reg;
    assign dat_o   = bus_dat_out;
    assign inta_o  = spif && spcr[7];
    // sck_o is forced to 0 when core disabled
    assign sck_o   = spcr[6] ? (spcr[3] ^ sck_phase) : 1'b0;

    // --------------------------------------------------------------------
    // Main sequential block (reset + state updates)
    // --------------------------------------------------------------------
    logic [7:0] spcr_next; // moved decl
    logic [7:0] sper_next; // moved decl
    logic        spif_next; // moved decl
    logic        wcol_next; // moved decl
    logic [1:0] w_wr_ptr_n; // moved decl
    logic [1:0] w_rd_ptr_n; // moved decl
    logic [2:0] w_cnt_n; // moved decl
    logic [1:0] r_wr_ptr_n; // moved decl
    logic [1:0] r_rd_ptr_n; // moved decl
    logic [2:0] r_cnt_n; // moved decl
    state_t       state_n; // moved decl
    logic [7:0] shift_out_n; // moved decl
    logic [7:0] shift_in_n; // moved decl
    logic [2:0] bit_cnt_n; // moved decl
    logic [15:0] period_n; // moved decl
    logic [15:0] half_period_n; // moved decl
    logic [15:0] half_cnt_n; // moved decl
    logic         sck_phase_n; // moved decl
    logic         edge_tick_n; // moved decl
    logic         mosi_n; // moved decl
    logic [1:0] block_cnt_n; // moved decl
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous reset (active low)
            spcr            <= 8'h10;
            sper            <= 8'h00;
            spif            <= 1'b0;
            wcol            <= 1'b0;
            ack_reg         <= 1'b0;
            bus_dat_out     <= 8'h00;
            // FIFOs empty
            w_wr_ptr        <= 2'd0;
            w_rd_ptr        <= 2'd0;
            w_cnt           <= 3'd0;
            r_wr_ptr        <= 2'd0;
            r_rd_ptr        <= 2'd0;
            r_cnt           <= 3'd0;
            // Transfer engine idle
            state           <= IDLE;
            shift_out       <= 8'h00;
            shift_in        <= 8'h00;
            bit_cnt         <= 3'd0;
            period          <= 16'd2;
            half_period     <= 16'd1;
            half_cnt        <= 16'd0;
            sck_phase       <= 1'b0;
            mosi_o          <= 1'b0;
            block_cnt       <= 2'd0;
        end else begin
            // ----------------------------------------------------------------
            // Default next‑state values (hold)
            // ----------------------------------------------------------------
            ack_next        = 1'b0;
            bus_dat_next    = bus_dat_out;

            // registers
            spcr_next = spcr;
            sper_next = sper;
            spif_next = spif;
            wcol_next = wcol;

            // FIFO control
            w_wr_ptr_n = w_wr_ptr;
            w_rd_ptr_n = w_rd_ptr;
            w_cnt_n = w_cnt;

            r_wr_ptr_n = r_wr_ptr;
            r_rd_ptr_n = r_rd_ptr;
            r_cnt_n = r_cnt;

            // Transfer engine defaults
            state_n = state;
            shift_out_n = shift_out;
            shift_in_n = shift_in;
            bit_cnt_n = bit_cnt;
            period_n = period;
            half_period_n = half_period;
            half_cnt_n = half_cnt;
            sck_phase_n = sck_phase;
            edge_tick_n = 1'b0;
            mosi_n = mosi_o;
            block_cnt_n = block_cnt;

            // ----------------------------------------------------------------
            // Bus access handling (single‑cycle acknowledge)
            // ----------------------------------------------------------------
            if (cyc_i && stb_i) begin
                ack_next = 1'b1;
                if (we_i) begin   // Write access
                    unique case (adr_i)
                        2'b00: begin // SPCR
                            spcr_next[7] = dat_i[7];
                            spcr_next[6] = dat_i[6];
                            spcr_next[5] = dat_i[5];
                            // bit4 (MSTR) is read‑only 1
                            spcr_next[3] = dat_i[3];
                            spcr_next[2] = dat_i[2];
                            spcr_next[1:0] = dat_i[1:0];
                        end
                        2'b01: begin // SPSR (write‑clear)
                            if (dat_i[7]) spif_next = 1'b0;
                            if (dat_i[6]) wcol_next = 1'b0;
                        end
                        2'b10: begin // SPDR (write data)
                            if (spcr[6]) begin          // core enabled
                                if (w_cnt == 3'd4) begin
                                    wcol_next = 1'b1; // collision
                                end else begin
                                    write_fifo[w_wr_ptr] = dat_i;
                                    w_wr_ptr_n = w_wr_ptr + 2'd1;
                                    w_cnt_n    = w_cnt + 3'd1;
                                end
                            end
                        end
                        2'b11: begin // SPER
                            sper_next[7:6] = dat_i[7:6];
                            sper_next[5:2] = dat_i[5:2];
                            sper_next[1:0] = dat_i[1:0];
                        end
                    endcase
                end else begin   // Read access
                    unique case (adr_i)
                        2'b00: begin // SPCR read (MSTR forced 1)
                            bus_dat_next = {spcr[7:5], 1'b1, spcr[3:0]};
                        end
                        2'b01: begin // SPSR read
                            bus_dat_next = {
                                spif,                     // bit7
                                wcol,                     // bit6
                                2'b00,                    // bits5‑4
                                (w_cnt == 3'd4),          // WFFULL bit3
                                (w_cnt == 3'd0),          // WFEMPTY bit2
                                (r_cnt == 3'd4),          // RFFULL bit1
                                (r_cnt == 3'd0)           // RFEMPTY bit0
                            };
                        end
                        2'b10: begin // SPDR read (pop read FIFO)
                            if (r_cnt != 3'd0) begin
                                bus_dat_next = read_fifo[r_rd_ptr];
                                r_rd_ptr_n   = r_rd_ptr + 2'd1;
                                r_cnt_n      = r_cnt - 3'd1;
                            end else begin
                                bus_dat_next = 8'h00;
                            end
                        end
                        2'b11: begin // SPER read
                            bus_dat_next = sper;
                        end
                    endcase
                end
            end

            // ----------------------------------------------------------------
            // Transfer engine (SPI master)
            // ----------------------------------------------------------------
            // Core disabled handling
            if (!spcr_next[6]) begin
                // Abort transfer, clear FIFOs, reset counters
                state_n          = IDLE;
                
                sck_phase_n      = 1'b0;
                w_wr_ptr_n       = 2'd0;
                w_rd_ptr_n       = 2'd0;
                w_cnt_n          = 3'd0;
                r_wr_ptr_n       = 2'd0;
                r_rd_ptr_n       = 2'd0;
                r_cnt_n          = 3'd0;
                spif_next        = 1'b0;
                block_cnt_n      = 2'd0;
            end else begin
                // Core enabled
                // Compute period from current rate code
                period_n      = period_from_code({sper_next[7:6], spcr_next[1:0]});
                half_period_n = period_n >> 1;

                unique case (state)
                    IDLE: begin
                        // Start a new transfer if data present
                        if (w_cnt != 3'd0) begin
                            // Load byte from write FIFO
                            shift_out_n      = write_fifo[w_rd_ptr];
                            w_rd_ptr_n      = w_rd_ptr + 2'd1;
                            w_cnt_n         = w_cnt - 3'd1;
                            shift_in_n      = 8'h0;
                            bit_cnt_n       = 3'd0;
                            sck_phase_n     = 1'b0;   // idle level
                            half_cnt_n      = 16'd0;
                            // MOSI for first bit when CPHA=0
                            if (spcr_next[2] == 1'b0)
                                mosi_n = shift_out[7];
                            state_n         = ACTIVE;
                        end
                    end
                    ACTIVE: begin
                        // Count half‑period cycles
                        if (half_cnt == half_period_n-1) begin
                            half_cnt_n = 16'd0;
                            sck_phase_n = ~sck_phase;
                            edge_tick_n = 1'b1;
                        end else begin
                            half_cnt_n = half_cnt + 16'd1;
                        end

                        if (edge_tick_n) begin
                            if (sck_phase) begin
                                // ---- Leading edge ----
                                if (spcr_next[2]) begin // CPHA = 1, MOSI changes now
                                    mosi_n = shift_out[7 - bit_cnt];
                                end
                            end else begin
                                // ---- Trailing edge ----
                                // Sample MISO
                                shift_in_n[7 - bit_cnt] = miso_i;

                                if (bit_cnt == 3'd7) begin
                                    // Byte transfer completed
                                    // Push received byte into read FIFO (if space)
                                    if (r_cnt != 3'd4) begin
                                        read_fifo[r_wr_ptr] = shift_in;
                                        r_wr_ptr_n = r_wr_ptr + 2'd1;
                                        r_cnt_n    = r_cnt + 3'd1;
                                    end
                                    // Update SPIF block counter
                                    if (block_cnt == sper_next[7:6]) begin
                                        spif_next   = 1'b1;
                                        block_cnt_n = 2'd0;
                                    end else begin
                                        block_cnt_n = block_cnt + 2'd1;
                                    end

                                    // Start next byte immediately if pending
                                    if (w_cnt != 3'd0) begin
                                        shift_out_n = write_fifo[w_rd_ptr];
                                        w_rd_ptr_n = w_rd_ptr + 2'd1;
                                        w_cnt_n    = w_cnt - 3'd1;
                                        shift_in_n = 8'h0;
                                        bit_cnt_n  = 3'd0;
                                        // MOSI for CPHA=0
                                        if (spcr_next[2] == 1'b0)
                                            mosi_n = shift_out[7];
                                        // keep ACTIVE state, sck_phase already 0 (idle)
                                    end else begin
                                        // No more data – go idle
                                        state_n      = IDLE;
                                    end
                                end else begin
                                    // Advance to next bit
                                    bit_cnt_n = bit_cnt + 3'd1;
                                    // Prepare MOSI for next bit when CPHA=0
                                    if (spcr_next[2] == 1'b0) begin
                                        mosi_n = shift_out[7 - (bit_cnt + 3'd1)];
                                    end
                                end
                            end
                        end
                    end
                endcase
            end

            // ----------------------------------------------------------------
            // Register update
            // ----------------------------------------------------------------
            ack_reg          <= ack_next;
            bus_dat_out     <= bus_dat_next;
            spcr             <= spcr_next;
            sper             <= sper_next;
            spif             <= spif_next;
            wcol             <= wcol_next;

            w_wr_ptr         <= w_wr_ptr_n;
            w_rd_ptr         <= w_rd_ptr_n;
            w_cnt            <= w_cnt_n;

            r_wr_ptr         <= r_wr_ptr_n;
            r_rd_ptr         <= r_rd_ptr_n;
            r_cnt            <= r_cnt_n;

            state            <= state_n;
            shift_out        <= shift_out_n;
            shift_in         <= shift_in_n;
            bit_cnt          <= bit_cnt_n;
            period           <= period_n;
            half_period      <= half_period_n;
            half_cnt         <= half_cnt_n;
            sck_phase        <= sck_phase_n;
            mosi_o           <= mosi_n;
            block_cnt        <= block_cnt_n;
        end
    end
endmodule
