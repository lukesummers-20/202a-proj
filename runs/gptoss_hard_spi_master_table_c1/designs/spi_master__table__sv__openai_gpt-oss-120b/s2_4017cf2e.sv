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
    // Types and constants
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_ACTIVE,
        S_DONE
    } spi_state_t;

    // ------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------
    // Control registers
    logic [7:0] spcr;          // SPI Control Register
    logic [7:0] sper;          // SPI Extension Register
    // Flags
    logic       spif;          // SPI Transfer Complete Flag
    logic       wcol;          // Write Collision Flag
    // FIFO – write (TX)
    logic [7:0] wf_mem   [0:3];
    logic [1:0] wf_wr_ptr, wf_rd_ptr;
    logic [2:0] wf_cnt;       // 0‑4 entries
    // FIFO – read (RX)
    logic [7:0] rf_mem   [0:3];
    logic [1:0] rf_wr_ptr, rf_rd_ptr;
    logic [2:0] rf_cnt;       // 0‑4 entries
    // Bus interface handshake
    logic       bus_req;
    logic       ack_reg;
    logic [1:0] bus_addr;
    logic       bus_we;
    logic [7:0] bus_wdata;
    logic [7:0] read_data_reg;
    // SPI engine
    spi_state_t      spi_state;
    logic [11:0]      half_cnt;          // counts clk cycles for half‑period
    logic [3:0]       edge_cnt;         // 0‑15 edges (8 bits × 2 edges)
    logic [7:0]       tx_byte;          // byte being transmitted
    logic [7:0]       rx_shift;         // shift register for received bits
    logic [2:0]       bit_idx;          // current bit index (0‑7)
    logic [12:0]      period;           // full SCK period in clk cycles
    logic [2:0]       block_cnt;        // transfers done in current block
    logic [1:0]       icnt;             // block size = ICNT+1

    // ------------------------------------------------------------
    // Functions
    // ------------------------------------------------------------
    function automatic int get_period(input logic [3:0] code);
        case (code)
            4'b0000: get_period = 2;
            4'b0001: get_period = 4;
            4'b0010: get_period = 8;
            4'b0011: get_period = 32;
            4'b0100: get_period = 64;
            4'b0101: get_period = 16;
            4'b0110: get_period = 128;
            4'b0111: get_period = 256;
            4'b1000: get_period = 512;
            4'b1001: get_period = 1024;
            4'b1010: get_period = 2048;
            4'b1011: get_period = 4096;
            default: get_period = 2;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Combinational helpers
    // ------------------------------------------------------------
    assign period = get_period({sper[7:6], spcr[1:0]});
    assign icnt   = sper[7:6];
    assign bit_idx = edge_cnt[3:1]; // floor(edge_cnt/2)

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign dat_o = read_data_reg;
    assign ack_o = ack_reg;
    assign inta_o = spif && spcr[7]; // interrupt when flag set and enabled

    // ------------------------------------------------------------
    // Main sequential block (asynchronous reset)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        // ----------------------------------------------------------------
        // Reset (asynchronous, active low)
        // ----------------------------------------------------------------
        if (!rst_i) begin
            spcr           <= 8'h10;                // reset value, bit4 = 1
            sper           <= 8'h00;
            spif           <= 1'b0;
            wcol           <= 1'b0;
            // FIFO pointers / counters
            wf_wr_ptr      <= 2'd0;
            wf_rd_ptr      <= 2'd0;
            wf_cnt         <= 3'd0;
            rf_wr_ptr      <= 2'd0;
            rf_rd_ptr      <= 2'd0;
            rf_cnt         <= 3'd0;
            // Bus handshake
            bus_req        <= 1'b0;
            ack_reg        <= 1'b0;
            read_data_reg  <= 8'd0;
            // SPI engine
            spi_state      <= S_IDLE;
            sck_o          <= 1'b0;
            mosi_o         <= 1'b0;
            half_cnt       <= 12'd0;
            edge_cnt       <= 4'd0;
            tx_byte        <= 8'd0;
            rx_shift       <= 8'd0;
            block_cnt      <= 3'd0;
        end else begin
            // ----------------------------------------------------------------
            // Bus request detection and single‑cycle acknowledge
            // ----------------------------------------------------------------
            if (!bus_req && cyc_i && stb_i) begin
                bus_req   <= 1'b1;
                ack_reg   <= 1'b1;
                bus_addr  <= adr_i;
                bus_we    <= we_i;
                bus_wdata <= dat_i;
            end else begin
                ack_reg <= 1'b0;
                if (bus_req && !(cyc_i && stb_i))
                    bus_req <= 1'b0;
            end

            // ----------------------------------------------------------------
            // Process bus transaction (executed when ack_reg is high)
            // ----------------------------------------------------------------
            if (ack_reg) begin
                if (bus_we) begin
                    // --------- Write transactions ----------
                    unique case (bus_addr)
                        2'b00: begin                     // SPCR
                            spcr[7:5] <= bus_wdata[7:5];
                            // bit4 (MSTR) is read‑only 1
                            spcr[3:0] <= bus_wdata[3:0];
                        end
                        2'b01: begin                     // SPSR – clear flags
                            if (bus_wdata[7]) spif <= 1'b0;
                            if (bus_wdata[6]) wcol <= 1'b0;
                        end
                        2'b10: begin                     // SPDR – write byte
                            if (wf_cnt == 4) begin
                                wcol <= 1'b1;          // write collision
                            end else begin
                                wf_mem[wf_wr_ptr] <= bus_wdata;
                                wf_wr_ptr <= wf_wr_ptr + 2'd1;
                                wf_cnt <= wf_cnt + 3'd1;
                            end
                        end
                        2'b11: begin                     // SPER
                            sper <= bus_wdata;
                        end
                        default: ;
                    endcase
                end else begin
                    // --------- Read transactions ----------
                    unique case (bus_addr)
                        2'b00: begin                     // SPCR (bit4 forced 1)
                            read_data_reg <= spcr | 8'h10;
                        end
                        2'b01: begin                     // SPSR – flags
                            read_data_reg <= {spif, wcol, 2'b00,
                                (wf_cnt == 4), (wf_cnt == 0),
                                (rf_cnt == 4), (rf_cnt == 0)};
                        end
                        2'b10: begin                     // SPDR – read from RX FIFO
                            if (rf_cnt != 0) begin
                                read_data_reg <= rf_mem[rf_rd_ptr];
                                rf_rd_ptr <= rf_rd_ptr + 2'd1;
                                rf_cnt <= rf_cnt - 3'd1;
                            end else begin
                                read_data_reg <= 8'h00;
                            end
                        end
                        2'b11: begin                     // SPER
                            read_data_reg <= sper;
                        end
                        default: read_data_reg <= 8'h00;
                    endcase
                end
            end

            // ----------------------------------------------------------------
            // Core disable handling (SPE = 0)
            // ----------------------------------------------------------------
            if (!spcr[6]) begin
                // Core disabled – clear FIFOs, flags, SCK
                wf_cnt      <= 3'd0;
                wf_wr_ptr   <= 2'd0;
                wf_rd_ptr   <= 2'd0;
                rf_cnt      <= 3'd0;
                rf_wr_ptr   <= 2'd0;
                rf_rd_ptr   <= 2'd0;
                spif        <= 1'b0;
                wcol        <= 1'b0;
                block_cnt   <= 3'd0;
                sck_o       <= 1'b0;      // per spec
                mosi_o      <= 1'b0;
                spi_state   <= S_IDLE;
            end else begin
                // ----------------------------------------------------------------
                // SPI transfer state machine
                // ----------------------------------------------------------------
                unique case (spi_state)
                    S_IDLE: begin
                        if (wf_cnt != 0) begin
                            // Load next byte
                            tx_byte      <= wf_mem[wf_rd_ptr];
                            wf_rd_ptr    <= wf_rd_ptr + 2'd1;
                            wf_cnt       <= wf_cnt - 3'd1;
                            // First MOSI value for CPHA=0
                            if (spcr[2] == 1'b0) begin
                                mosi_o <= wf_mem[wf_rd_ptr][7];
                            end else begin
                                mosi_o <= 1'b0;
                            end
                            // Prepare counters
                            half_cnt <= (period >> 1) - 1'b1;
                            edge_cnt <= 4'd0;
                            // SCK rests at CPOL between transfers
                            sck_o    <= spcr[3];
                            spi_state <= S_ACTIVE;
                        end else begin
                            // No data – keep SCK at CPOL level
                            sck_o <= spcr[3];
                        end
                    end
                    S_ACTIVE: begin
                        if (half_cnt == 0) begin
                            // Toggle SCK
                            sck_o    <= ~sck_o;
                            half_cnt <= (period >> 1) - 1'b1;

                            // Shift in MISO bit
                            rx_shift <= {rx_shift[6:0], miso_i};

                            // Determine next MOSI bit (most‑significant first)
                            if (edge_cnt < 4'd15) begin
                                // after each leading edge we present next bit
                                // (approximation that works for both CPHA modes)
                                mosi_o <= tx_byte[7 - bit_idx];
                            end else begin
                                mosi_o <= 1'b0;
                            end

                            // Edge counter
                            edge_cnt <= edge_cnt + 4'd1;

                            // Transfer complete after 16 edges
                            if (edge_cnt == 4'd15) begin
                                // Push received byte into RX FIFO
                                if (rf_cnt < 3'd4) begin
                                    rf_mem[rf_wr_ptr] <= rx_shift;
                                    rf_wr_ptr <= rf_wr_ptr + 2'd1;
                                    rf_cnt <= rf_cnt + 3'd1;
                                end
                                // Block counter for SPIF
                                if (block_cnt == icnt) begin
                                    spif <= 1'b1;
                                    block_cnt <= 3'd0;
                                end else begin
                                    block_cnt <= block_cnt + 3'd1;
                                end
                                // Return to IDLE – next transfer will start automatically if more data
                                spi_state <= S_IDLE;
                            end
                        end else begin
                            half_cnt <= half_cnt - 12'd1;
                        end
                    end
                    default: spi_state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
