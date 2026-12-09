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
    // Parameters and Types
    // ------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTRW  = $clog2(DEPTH);

    typedef enum logic [1:0] {
        IDLE,
        RUN
    } spi_state_t;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    // Control register SPCR
    logic [7:0] spcr_reg;
    // Extension register SPER
    logic [7:0] sper_reg;
    // Status flags
    logic        spif;      // bit7 of SPSR
    logic        wcol;      // bit6 of SPSR
    // Interrupt request (registered)
    logic        inta_q;

    // ------------------------------------------------------------
    // FIFO declarations
    // ------------------------------------------------------------
    // Write FIFO (bytes to transmit)
    logic [7:0] w_fifo [DEPTH];
    logic [PTRW-1:0] w_wr_ptr, w_rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] w_cnt; // 0..4

    // Read FIFO (received bytes)
    logic [7:0] r_fifo [DEPTH];
    logic [PTRW-1:0] r_wr_ptr, r_rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] r_cnt; // 0..4

    // ------------------------------------------------------------
    // Bus interface
    // ------------------------------------------------------------
    logic read_stb;
    logic write_stb;
    assign read_stb  = cyc_i && stb_i && !we_i;
    assign write_stb = cyc_i && stb_i &&  we_i;

    // Acknowledge is a single-cycle pulse when cycle and strobe are high
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) ack_o <= 1'b0;
        else       ack_o <= cyc_i && stb_i;
    end

    // ------------------------------------------------------------
    // Register read multiplexer
    // ------------------------------------------------------------
    logic [7:0] read_data_mux;
    always_comb begin
        unique case (adr_i)
            2'd0: begin // SPCR
                read_data_mux = {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
            end
            2'd1: begin // SPSR
                read_data_mux = {
                    spif,            // bit7
                    wcol,            // bit6
                    2'b00,           // bits5-4 read as 0
                    (w_cnt == DEPTH),// WFFULL bit3
                    (w_cnt == 0),    // WFEMPTY bit2
                    (r_cnt == DEPTH),// RFFULL bit1
                    (r_cnt == 0)     // RFEMPTY bit0
                };
            end
            2'd2: begin // SPDR
                // Return oldest byte from read FIFO (if any)
                if (r_cnt != 0)
                    read_data_mux = r_fifo[r_rd_ptr];
                else
                    read_data_mux = 8'h00;
            end
            2'd3: begin // SPER
                read_data_mux = sper_reg;
            end
            default: read_data_mux = 8'h00;
        endcase
    end

    // Capture read data when ack is asserted
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) dat_o <= 8'h00;
        else if (ack_o && read_stb) dat_o <= read_data_mux;
    end

    // ------------------------------------------------------------
    // Write handling
    // ------------------------------------------------------------
    // Helper: write to SPCR
    logic spcr_we;
    assign spcr_we = write_stb && (adr_i == 2'd0);
    // Helper: write to SPER
    logic sper_we;
    assign sper_we = write_stb && (adr_i == 2'd3);
    // Helper: write to SPSR (clear flags)
    logic spsr_we;
    assign spsr_we = write_stb && (adr_i == 2'd1);
    // Helper: write to SPDR (push to write FIFO)
    logic spdr_we;
    assign spdr_we = write_stb && (adr_i == 2'd2);

    // ------------------------------------------------------------
    // FIFO management
    // ------------------------------------------------------------
    // Write FIFO push
    logic w_fifo_push;
    assign w_fifo_push = spdr_we && spcr_reg[6] && (w_cnt < DEPTH);
    // Write FIFO overflow (set WCOL)
    logic w_fifo_overflow;
    assign w_fifo_overflow = spdr_we && spcr_reg[6] && (w_cnt == DEPTH);

    // Write FIFO pop (when a transfer starts)
    logic w_fifo_pop;
    // Read FIFO pop (when SPDR read)
    logic r_fifo_pop;

    // ------------------------------------------------------------
    // SPI Engine
    // ------------------------------------------------------------
    // Combined rate code
    logic [3:0] rate_code;
    assign rate_code = {sper_reg[1:0], spcr_reg[1:0]};

    // Function to map rate code to full period in clk cycles
    function automatic int period_from_code(input logic [3:0] code);
        case (code)
            4'd0:  period_from_code = 2;
            4'd1:  period_from_code = 4;
            4'd2:  period_from_code = 8;
            4'd3:  period_from_code = 32;
            4'd4:  period_from_code = 64;
            4'd5:  period_from_code = 16;
            4'd6:  period_from_code = 128;
            4'd7:  period_from_code = 256;
            4'd8:  period_from_code = 512;
            4'd9:  period_from_code = 1024;
            4'd10: period_from_code = 2048;
            4'd11: period_from_code = 4096;
            default: period_from_code = 2;
        endcase
    endfunction

    // Period counters
    logic [$clog2(4096)-1:0] full_period;
    logic [$clog2(4096)-1:0] half_period;
    always_comb begin
        full_period = period_from_code(rate_code);
        half_period = full_period >> 1; // guaranteed integer
    end

    // SPI state machine
    spi_state_t spi_state, spi_state_nxt;
    logic [2:0] bit_cnt; // 0..7
    logic [$clog2(4096)-1:0] half_cnt; // counts down half-period
    logic phase;        // 0 = CPOL level, 1 = opposite
    logic phase_prev;
    logic leading_edge, trailing_edge;

    // Shift registers
    logic [7:0] shift_out; // data to transmit
    logic [7:0] shift_in;  // data being received

    // Transfer block counter for SPIF generation
    logic [1:0] icnt;          // from SPER bits [7:6]
    logic [3:0] block_cnt;     // counts transfers in current block (0..ICNT)

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Reset all registers
            spcr_reg          <= 8'h10; // reset value with SPE=0, MSTR=1, etc.
            sper_reg          <= 8'h00;
            spif              <= 1'b0;
            wcol              <= 1'b0;
            inta_q            <= 1'b0;

            // FIFOs
            w_wr_ptr          <= '0;
            w_rd_ptr          <= '0;
            w_cnt             <= 0;
            r_wr_ptr          <= '0;
            r_rd_ptr          <= '0;
            r_cnt             <= 0;

            // SPI engine
            spi_state         <= IDLE;
            phase             <= 1'b0;
            half_cnt          <= 0;
            bit_cnt           <= 0;
            shift_out         <= 8'h00;
            shift_in          <= 8'h00;
            block_cnt         <= 0;
            mosi_o            <= 1'b0;
            sck_o             <= 1'b0;
        end else begin
            // ------- Bus writes -------
            // SPCR write
            if (spcr_we) begin
                spcr_reg[7]  <= dat_i[7]; // SPIE
                spcr_reg[6]  <= dat_i[6]; // SPE
                spcr_reg[5]  <= dat_i[5]; // reserved (store)
                // bit4 forced to 1 on read, keep original value for completeness
                spcr_reg[3]  <= dat_i[3]; // CPOL
                spcr_reg[2]  <= dat_i[2]; // CPHA
                spcr_reg[1:0]<= dat_i[1:0]; // SPR
            end

            // SPER write
            if (sper_we) begin
                sper_reg[7:6] <= dat_i[7:6]; // ICNT
                sper_reg[5:2] <= dat_i[5:2]; // reserved
                sper_reg[1:0] <= dat_i[1:0]; // ESPR
            end

            // SPSR write (clear flags)
            if (spsr_we) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end

            // SPDR write (push to write FIFO)
            if (w_fifo_overflow) begin
                wcol <= 1'b1; // set write collision flag
            end else if (w_fifo_push) begin
                w_fifo[w_wr_ptr] <= dat_i;
                w_wr_ptr <= w_wr_ptr + 1'b1;
                w_cnt <= w_cnt + 1'b1;
            end
            // When SPE is 0, writes are ignored (do nothing else)

            // ------- Read FIFO pop -------
            r_fifo_pop <= 1'b0;
            if (read_stb && (adr_i == 2'd2) && (r_cnt != 0)) begin
                r_fifo_pop <= 1'b1;
                // Data already captured in dat_o by earlier always_ff
            end

            // ------- Write FIFO pop for SPI transfer -------
            w_fifo_pop <= 1'b0;
            if (spi_state == IDLE && spcr_reg[6] && (w_cnt != 0)) begin
                // start a new transfer
                w_fifo_pop <= 1'b1;
            end

            // ------- FIFO count updates -------
            // Write FIFO pop
            if (w_fifo_pop) begin
                w_rd_ptr <= w_rd_ptr + 1'b1;
                w_cnt    <= w_cnt - 1'b1;
            end
            // Read FIFO pop
            if (r_fifo_pop) begin
                r_rd_ptr <= r_rd_ptr + 1'b1;
                r_cnt    <= r_cnt - 1'b1;
            end

            // ------- SPI Engine State Machine -------
            // Default next-state holds current
            spi_state_nxt = spi_state;

            // Phase handling
            phase_prev = phase;

            // Half-period counter
            if (spi_state != IDLE) begin
                if (half_cnt == 0) begin
                    // toggle phase
                    phase    <= ~phase;
                    half_cnt <= half_period - 1;
                end else begin
                    half_cnt <= half_cnt - 1'b1;
                end
            end else begin
                half_cnt <= 0;
                phase    <= 1'b0; // idle keeps sck at CPOL level (will be forced 0 when disabled)
            end

            // Edge detection
            leading_edge  = (phase_prev == 1'b0 && phase == 1'b1);
            trailing_edge = (phase_prev == 1'b1 && phase == 1'b0);

            // SPI enable handling
            if (!spcr_reg[6]) begin
                // Core disabled: reset engine and outputs
                spi_state      <= IDLE;
                sck_o          <= 1'b0;
                mosi_o         <= 1'b0;
                spif           <= 1'b0;
                block_cnt      <= 0;
                // clear any ongoing transfer
            end else begin
                // Core enabled
                case (spi_state)
                    IDLE: begin
                        if (w_fifo_pop) begin
                            // Load shift register from FIFO
                            shift_out <= w_fifo[w_rd_ptr];
                            shift_in  <= 8'h00;
                            bit_cnt   <= 3'd0;
                            // Prepare first MOSI bit (CPHA=0 case)
                            if (!spcr_reg[2]) begin // CPHA = 0
                                mosi_o <= w_fifo[w_rd_ptr][7];
                            end
                            // Start counting half periods
                            half_cnt <= half_period - 1'b1;
                            phase    <= 1'b0; // start from CPOL level
                            spi_state <= RUN;
                        end
                    end
                    RUN: begin
                        // Handle edges
                        if (leading_edge) begin
                            // Sample MISO (CPHA=0) or (CPHA=1) later
                            if (!spcr_reg[2]) begin // CPHA=0 sample on leading
                                shift_in <= {shift_in[6:0], miso_i};
                            end
                            // For CPHA=1, output MOSI on leading edge
                            if (spcr_reg[2]) begin
                                mosi_o <= shift_out[7];
                                shift_out <= {shift_out[6:0], 1'b0};
                            end
                        end
                        if (trailing_edge) begin
                            // Sample MISO (CPHA=1) or (CPHA=0) already done
                            if (spcr_reg[2]) begin // CPHA=1 sample on trailing
                                shift_in <= {shift_in[6:0], miso_i};
                            end
                            // For CPHA=0, output next MOSI on trailing edge
                            if (!spcr_reg[2]) begin
                                mosi_o <= shift_out[7];
                                shift_out <= {shift_out[6:0], 1'b0};
                            end
                            // Increment bit counter after trailing edge
                            if (bit_cnt == 3'd7) begin
                                // Transfer complete
                                // Push received byte into read FIFO if space
                                if (r_cnt < DEPTH) begin
                                    r_fifo[r_wr_ptr] <= shift_in;
                                    r_wr_ptr <= r_wr_ptr + 1'b1;
                                    r_cnt    <= r_cnt + 1'b1;
                                end
                                // Update block counter for SPIF
                                icnt <= sper_reg[7:6];
                                if (block_cnt == icnt) begin
                                    spif      <= 1'b1;
                                    block_cnt <= 4'd0;
                                end else begin
                                    block_cnt <= block_cnt + 1'b1;
                                end
                                // Determine next action: stay in RUN if more data, else go IDLE
                                if (w_cnt != 0) begin
                                    // Load next byte immediately (pop FIFO)
                                    shift_out <= w_fifo[w_rd_ptr];
                                    shift_in  <= 8'h00;
                                    bit_cnt   <= 3'd0;
                                    // Prepare MOSI for next byte (CPHA=0 case)
                                    if (!spcr_reg[2]) begin
                                        mosi_o <= w_fifo[w_rd_ptr][7];
                                    end
                                    // Keep half_cnt as it is (continue timing)
                                    // Phase stays at CPOL level after trailing edge (phase == 0)
                                    // No state change, continue RUN
                                end else begin
                                    spi_state <= IDLE;
                                end
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end
                        // Generate sck_o
                        sck_o <= spcr_reg[3] ^ phase; // CPOL ^ phase
                    end
                endcase
            end

            // Update state register (if not overridden)
            spi_state <= spi_state_nxt;

            // Interrupt generation (registered, may be delayed a cycle)
            inta_q <= spif && spcr_reg[7];
            inta_o <= inta_q;
        end
    end

    // ------------------------------------------------------------
    // Output assignments for disabled core
    // ------------------------------------------------------------
    // When core disabled, force sck_o low regardless of CPOL
    always_comb begin
        if (!spcr_reg[6]) sck_o = 1'b0;
    end

endmodule
