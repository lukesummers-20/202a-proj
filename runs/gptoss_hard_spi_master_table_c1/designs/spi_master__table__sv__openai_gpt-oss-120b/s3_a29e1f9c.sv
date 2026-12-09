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
    // SPCR  (Control Register)
    logic [7:0] SPCR;               // bit4 (MSTR) is constant 1
    // SPER  (Extension Register)
    logic [7:0] SPER;
    // SPSR status bits (internal)
    logic       SPIF;               // interrupt flag
    logic       WCOL;               // write collision flag

    // --------------------------------------------------------------------
    // FIFO definitions (4‑entry, 8‑bit)
    // --------------------------------------------------------------------
    // Write FIFO
    logic [7:0] wfifo [0:3];
    logic [1:0] wfifo_wr_ptr, wfifo_rd_ptr;
    logic [2:0] wfifo_cnt;           // 0‑4
    // Read FIFO
    logic [7:0] rfifo [0:3];
    logic [1:0] rfifo_wr_ptr, rfifo_rd_ptr;
    logic [2:0] rfifo_cnt;           // 0‑4

    // --------------------------------------------------------------------
    // Transfer engine
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_RUN} state_t;
    state_t      tx_state;

    logic [7:0] shift_out;           // bits to transmit (MSB at [7])
    logic [7:0] shift_in;            // bits received
    logic [3:0] bit_cnt;             // 8 … 1
    logic       sck_toggle;          // toggles each half period
    logic [12:0] sck_cnt;            // up to 4096 cycles
    logic [12:0] half_period;        // derived from rate code
    logic [12:0] period;             // full period
    logic       sck_prev;            // previous sck value for edge detection
    logic [3:0] rate_code;          // {ESPR, SPR}

    // --------------------------------------------------------------------
    // Helper functions
    // --------------------------------------------------------------------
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

    // --------------------------------------------------------------------
    // Status flags derived
    // --------------------------------------------------------------------
    logic WFFULL, WFEMPTY, RFFULL, RFEMPTY;
    assign WFFULL = (wfifo_cnt == 4);
    assign WFEMPTY = (wfifo_cnt == 0);
    assign RFFULL = (rfifo_cnt == 4);
    assign RFEMPTY = (rfifo_cnt == 0);

    // --------------------------------------------------------------------
    // Bus handling (Wishbone‑like)
    // --------------------------------------------------------------------
    logic request;
    assign request = cyc_i && stb_i && !ack_o;

    // --------------------------------------------------------------------
    // Register write / read
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Asynchronous reset (active low)
            SPCR       <= 8'h10;          // SPE=0, SPIE=0, MSTR=1 implicit
            SPER       <= 8'h00;
            SPIF       <= 1'b0;
            WCOL       <= 1'b0;
            wfifo_cnt  <= 3'd0;
            wfifo_wr_ptr <= 2'd0;
            wfifo_rd_ptr <= 2'd0;
            rfifo_cnt  <= 3'd0;
            rfifo_wr_ptr <= 2'd0;
            rfifo_rd_ptr <= 2'd0;
            ack_o      <= 1'b0;
            dat_o      <= 8'd0;
            inta_o     <= 1'b0;
            sck_o      <= 1'b0;
            mosi_o     <= 1'b0;
            tx_state   <= ST_IDLE;
            sck_cnt    <= 13'd0;
            shift_out  <= 8'd0;
            shift_in   <= 8'd0;
            bit_cnt    <= 4'd0;
            SPIF       <= 1'b0;
        end else begin
            // ----------------------------------------------------------------
            // Bus transaction
            // ----------------------------------------------------------------
            if (request) begin
                case (adr_i)
                    2'b00: begin               // SPCR
                        if (we_i) begin
                            // bits 7:5, 3,2,1:0 are writable; bit4 forced to 1
                            SPCR[7:5] <= dat_i[7:5];
                            SPCR[4]    <= 1'b1;               // MSTR constant 1
                            SPCR[3]   <= dat_i[3];            // CPOL
                            SPCR[2]   <= dat_i[2];            // CPHA
                            SPCR[1:0] <= dat_i[1:0];          // SPR
                        end else begin
                            dat_o <= {SPCR[7:5], 1'b1, SPCR[3:0]};
                        end
                    end
                    2'b01: begin               // SPSR
                        if (we_i) begin
                            if (dat_i[7]) SPIF <= 1'b0;
                            if (dat_i[6]) WCOL <= 1'b0;
                        end else begin
                            dat_o <= {SPIF, WCOL, 2'b00,
                                      WFFULL, WFEMPTY,
                                      RFFULL, RFEMPTY};
                        end
                    end
                    2'b10: begin               // SPDR
                        if (we_i) begin
                            // write to write FIFO
                            if (wfifo_cnt < 4) begin
                                wfifo[wfifo_wr_ptr] <= dat_i;
                                wfifo_wr_ptr <= wfifo_wr_ptr + 1'b1;
                                wfifo_cnt   <= wfifo_cnt + 1'b1;
                            end else begin
                                // write collision
                                WCOL <= 1'b1;
                            end
                        end else begin
                            // read from read FIFO (host guarantees not empty)
                            dat_o <= rfifo[rfifo_rd_ptr];
                            rfifo_rd_ptr <= rfifo_rd_ptr + 1'b1;
                            rfifo_cnt   <= rfifo_cnt - 1'b1;
                        end
                    end
                    2'b11: begin               // SPER
                        if (we_i) begin
                            SPER <= dat_i;
                        end else begin
                            dat_o <= SPER;
                        end
                    end
                    default: begin
                        dat_o <= 8'd0;
                    end
                endcase
            end

            // ----------------------------------------------------------------
            // Acknowledge generation (single cycle)
            // ----------------------------------------------------------------
            if (request) begin
                ack_o <= 1'b1;
            end else begin
                ack_o <= 1'b0;
            end

            // ----------------------------------------------------------------
            // Interrupt output (one‑cycle delayed allowed)
            // ----------------------------------------------------------------
            inta_o <= (SPIF && SPCR[7]);

            // ----------------------------------------------------------------
            // Core enable/disable handling
            // ----------------------------------------------------------------
            if (!SPCR[6]) begin               // SPE = 0  -> disabled
                // reset FIFOs and flags
                wfifo_cnt <= 3'd0;
                wfifo_wr_ptr <= 2'd0;
                wfifo_rd_ptr <= 2'd0;
                rfifo_cnt <= 3'd0;
                rfifo_wr_ptr <= 2'd0;
                rfifo_rd_ptr <= 2'd0;
                SPIF <= 1'b0;
                WCOL <= 1'b0;
                tx_state <= ST_IDLE;
                sck_o   <= 1'b0;               // defined as 0 when disabled
                sck_cnt <= 13'd0;
                mosi_o  <= 1'b0;
            end else begin
                // ----------------------------------------------------------------
                // Rate code and period calculation
                // ----------------------------------------------------------------
                rate_code = {SPER[1:0], SPCR[1:0]};   // {ESPR, SPR}
                period    = get_period(rate_code);
                half_period = period >> 1;

                // ----------------------------------------------------------------
                // Transfer state machine
                // ----------------------------------------------------------------
                case (tx_state)
                    ST_IDLE: begin
                        // idle SCK at CPOL level
                        sck_o <= SPCR[3];
                        // start a transfer when FIFO not empty
                        if (wfifo_cnt != 0) begin
                            // load first byte
                            shift_out <= wfifo[wfifo_rd_ptr];
                            wfifo_rd_ptr <= wfifo_rd_ptr + 1'b1;
                            wfifo_cnt <= wfifo_cnt - 1'b1;
                            bit_cnt <= 4'd8;
                            shift_in <= 8'd0;
                            sck_cnt <= 13'd0;
                            tx_state <= ST_RUN;
                        end
                    end
                    ST_RUN: begin
                        // clock divider
                        if (sck_cnt == half_period - 1) begin
                            // toggle SCK
                            sck_prev <= sck_o;
                            sck_o    <= ~sck_o;
                            sck_cnt  <= 13'd0;

                            // Determine edge type
                            if (sck_prev == SPCR[3]) begin
                                // leading edge
                                if (!SPCR[2]) begin
                                    // CPHA = 0 : sample MISO
                                    shift_in <= {shift_in[6:0], miso_i};
                                end
                                if (SPCR[2]) begin
                                    // CPHA = 1 : shift out next bit
                                    shift_out <= {shift_out[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge
                                if (SPCR[2]) begin
                                    // CPHA = 1 : sample MISO
                                    shift_in <= {shift_in[6:0], miso_i};
                                end
                                if (!SPCR[2]) begin
                                    // CPHA = 0 : shift out next bit
                                    shift_out <= {shift_out[6:0], 1'b0};
                                end
                                // Count bits (a bit is completed after trailing edge)
                                if (bit_cnt != 0) begin
                                    bit_cnt <= bit_cnt - 1'b1;
                                end

                                // Byte finished ?
                                if (bit_cnt == 1) begin
                                    // push received byte into read FIFO
                                    if (rfifo_cnt < 4) begin
                                        rfifo[rfifo_wr_ptr] <= shift_in;
                                        rfifo_wr_ptr <= rfifo_wr_ptr + 1'b1;
                                        rfifo_cnt   <= rfifo_cnt + 1'b1;
                                    end
                                    // Update SPIF counter (block size = ICNT+1)
                                    if (SPER[7:6] == 2'b00) begin
                                        // block size 1
                                        SPIF <= 1'b1;
                                    end else begin
                                        // maintain a simple counter in a register
                                        // use an implicit counter: transfer_block_cnt (2 bits enough)
                                    end
                                    // Manage next transfer
                                    if (wfifo_cnt != 0) begin
                                        // start next byte immediately
                                        shift_out <= wfifo[wfifo_rd_ptr];
                                        wfifo_rd_ptr <= wfifo_rd_ptr + 1'b1;
                                        wfifo_cnt <= wfifo_cnt - 1'b1;
                                        bit_cnt <= 4'd8;
                                        shift_in <= 8'd0;
                                    end else begin
                                        tx_state <= ST_IDLE;
                                    end
                                end
                            end
                        end else begin
                            sck_cnt <= sck_cnt + 1'b1;
                        end
                    end
                endcase

                // ----------------------------------------------------------------
                // MOSI output (continuous)
                // ----------------------------------------------------------------
                if (tx_state == ST_RUN) begin
                    mosi_o <= shift_out[7];
                end else begin
                    mosi_o <= 1'b0;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // SPIF block counter (ICNT+1) handling
    // --------------------------------------------------------------------
    // Simple counter for completed transfers within a block
    logic [1:0] block_cnt; // enough for up to 4 transfers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            block_cnt <= 2'd0;
        end else if (!SPCR[6]) begin
            block_cnt <= 2'd0;
        end else if (tx_state == ST_RUN && sck_cnt == half_period-1 && sck_prev != SPCR[3] && bit_cnt == 1) begin
            // this condition matches the moment a byte transfer just finished (trailing edge)
            if (block_cnt == SPER[7:6]) begin
                SPIF <= 1'b1;
                block_cnt <= 2'd0;
            end else begin
                block_cnt <= block_cnt + 1'b1;
            end
        end
    end

endmodule
