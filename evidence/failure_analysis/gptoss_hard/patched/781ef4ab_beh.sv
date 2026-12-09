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
    logic [7:0] spcr;          // control register
    logic [7:0] sper;          // extension register
    logic       spif;          // interrupt flag
    logic       wcol;          // write collision flag

    // ------------------------------------------------------------
    // FIFO definitions (4 entries each)
    // ------------------------------------------------------------
    // Write FIFO
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_wr_ptr, wf_rd_ptr;
    logic [2:0] wf_cnt; // 0..4

    // Read FIFO
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_wr_ptr, rf_rd_ptr;
    logic [2:0] rf_cnt; // 0..4

    // ------------------------------------------------------------
    // Bus interface
    // ------------------------------------------------------------
    logic bus_req;
    assign bus_req = cyc_i && stb_i && !ack_o;

    // ------------------------------------------------------------
    // Rate code handling
    // ------------------------------------------------------------
    logic [3:0] rate_code;
    assign rate_code = {sper[1:0], spcr[1:0]};

    logic [12:0] period;
    always_comb begin
        case (rate_code)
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
    end
    logic [12:0] half_period;
    assign half_period = period >> 1; // always integer

    // ------------------------------------------------------------
    // SPI core state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {S_IDLE, S_ACTIVE} state_t;
    state_t state, next_state;

    logic [7:0] tx_shift, rx_shift;
    logic [2:0] bit_cnt;          // 0..7
    logic [12:0] half_cnt;        // counts clk cycles for half period
    logic       cpol, cpha;
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    // Block counter for SPIF (ICNT+1 transfers)
    logic [1:0] icnt; // from sper[7:6]
    assign icnt = sper[7:6];
    logic [1:0] blk_cnt; // counts transfers modulo (ICNT+1)

    // ------------------------------------------------------------
    // Acknowledge and data output
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'd0;
        end else begin
            if (bus_req) begin
                ack_o <= 1'b1;
                case (adr_i)
                    2'b00: begin                 // SPCR
                        if (we_i) begin
                            spcr <= dat_i;
                        end else begin
                            // MSTR (bit4) always reads as 1
                            dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        end
                    end
                    2'b01: begin                 // SPSR
                        if (we_i) begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end else begin
                            dat_o <= {spif, wcol, 2'b00,
                                      (wf_cnt == 4), (wf_cnt == 0),
                                      (rf_cnt == 4), (rf_cnt == 0)};
                        end
                    end
                    2'b10: begin                 // SPDR
                        if (we_i) begin
                            if (wf_cnt < 4) begin
                                wf_mem[wf_wr_ptr] <= dat_i;
                                wf_wr_ptr <= wf_wr_ptr + 1'b1;
                                wf_cnt <= wf_cnt + 1'b1;
                            end else begin
                                wcol <= 1'b1;       // write collision
                            end
                        end else begin
                            // read from read FIFO (host guarantees non‑empty)
                            dat_o <= rf_mem[rf_rd_ptr];
                            rf_rd_ptr <= rf_rd_ptr + 1'b1;
                            rf_cnt <= rf_cnt - 1'b1;
                        end
                    end
                    2'b11: begin                 // SPER
                        if (we_i) begin
                            sper <= dat_i;
                        end else begin
                            dat_o <= sper;
                        end
                    end
                endcase
            end else begin
                ack_o <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Core reset / enable handling
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr          <= 8'h10;   // reset value disables core (SPE=0)
            sper          <= 8'h00;
            spif          <= 1'b0;
            wcol          <= 1'b0;
            wf_wr_ptr     <= 2'd0;
            wf_rd_ptr     <= 2'd0;
            wf_cnt        <= 3'd0;
            rf_wr_ptr     <= 2'd0;
            rf_rd_ptr     <= 2'd0;
            rf_cnt        <= 3'd0;
            sck_o         <= 1'b0;
            mosi_o        <= 1'b0;
            state         <= S_IDLE;
            tx_shift      <= 8'd0;
            rx_shift      <= 8'd0;
            bit_cnt       <= 3'd0;
            half_cnt      <= 13'd0;
            blk_cnt       <= 2'd0;
        end else begin
            // ----------------------------------------------------------------
            // Interrupt line
            // ----------------------------------------------------------------
            inta_o <= spif && spcr[7];

            // ----------------------------------------------------------------
            // Core enable/disable
            // ----------------------------------------------------------------
            if (!spcr[6]) begin                       // SPE = 0
                // abort any transfer, clear FIFOs and flags
                state       <= S_IDLE;
                sck_o       <= cpol;
                mosi_o      <= 1'b0;
                wf_wr_ptr   <= 2'd0;
                wf_rd_ptr   <= 2'd0;
                wf_cnt      <= 3'd0;
                rf_wr_ptr   <= 2'd0;
                rf_rd_ptr   <= 2'd0;
                rf_cnt      <= 3'd0;
                spif        <= 1'b0;
                wcol        <= 1'b0;
                blk_cnt     <= 2'd0;
            end else begin
                // ----------------------------------------------------------------
                // State machine
                // ----------------------------------------------------------------
                case (state)
                    S_IDLE: begin
                        // idle: keep SCK at CPOL
                        sck_o <= cpol;
                        // start a transfer if data available
                        if (wf_cnt != 0) begin
                            // load next byte
                            tx_shift <= cpha ? wf_mem[wf_rd_ptr] : {wf_mem[wf_rd_ptr][6:0],1'b0};
                            wf_rd_ptr <= wf_rd_ptr + 1'b1;
                            wf_cnt <= wf_cnt - 1'b1;

                            // preset MOSI for CPHA=0 (MSB first)
                            if (!cpha) mosi_o <= wf_mem[wf_rd_ptr][7];

                            bit_cnt <= 3'd0;
                            half_cnt <= 13'd0;
                            state   <= S_ACTIVE;
                        end
                    end
                    S_ACTIVE: begin
                        // generate SCK toggles every half_period cycles
                        if (half_cnt == half_period - 1) begin
                            // Edge occurs now
                            if (sck_o == cpol) begin
                                // ---- leading edge ----
                                if (cpha) begin
                                    // MOSI presented on leading edge
                                    mosi_o <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                end else begin
                                    // capture MISO on leading edge
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                end
                            end else begin
                                // ---- trailing edge ----
                                if (cpha) begin
                                    // capture MISO on trailing edge
                                    rx_shift <= {rx_shift[6:0], miso_i};
                                end else begin
                                    // MOSI presented on trailing edge
                                    mosi_o <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                end
                                // count bits after trailing edge
                                if (bit_cnt == 3'd7) begin
                                    // Transfer complete
                                    // push received byte into read FIFO
                                    if (rf_cnt < 4) begin
                                        rf_mem[rf_wr_ptr] <= rx_shift;
                                        rf_wr_ptr <= rf_wr_ptr + 1'b1;
                                        rf_cnt <= rf_cnt + 1'b1;
                                    end
                                    // update SPIF block counter
                                    if (blk_cnt == icnt) begin
                                        spif <= 1'b1;
                                        blk_cnt <= 2'd0;
                                    end else begin
                                        blk_cnt <= blk_cnt + 1'b1;
                                    end
                                    // decide next action
                                    if (wf_cnt != 0) begin
                                        // immediately start next byte
                                        tx_shift <= cpha ? wf_mem[wf_rd_ptr] : {wf_mem[wf_rd_ptr][6:0],1'b0};
                                        wf_rd_ptr <= wf_rd_ptr + 1'b1;
                                        wf_cnt <= wf_cnt - 1'b1;
                                        // preset MOSI for CPHA=0
                                        if (!cpha) mosi_o <= wf_mem[wf_rd_ptr][7];
                                        bit_cnt <= 3'd0;
                                        // stay in ACTIVE, sck will toggle next half period
                                    end else begin
                                        // no more data – go idle
                                        state <= S_IDLE;
                                    end
                                end else begin
                                    bit_cnt <= bit_cnt + 1'b1;
                                end
                            end
                            // toggle SCK
                            sck_o <= ~sck_o;
                            half_cnt <= 13'd0;
                        end else begin
                            half_cnt <= half_cnt + 1'b1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
