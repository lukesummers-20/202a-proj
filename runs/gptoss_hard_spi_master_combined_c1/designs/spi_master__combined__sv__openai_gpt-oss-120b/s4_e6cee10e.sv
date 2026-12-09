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
    logic [7:0] spcr_reg;   // control register
    logic [7:0] sper_reg;   // extension register
    // status flags
    logic       spif;
    logic       wcol;

    // ------------------------------------------------------------
    // Write FIFO (4 entries)
    // ------------------------------------------------------------
    logic [7:0] wfifo [0:3];
    logic [1:0] wptr_wr, wptr_rd;
    logic [2:0] wcnt;       // 0..4

    // ------------------------------------------------------------
    // Read FIFO (4 entries)
    // ------------------------------------------------------------
    logic [7:0] rfifo [0:3];
    logic [1:0] rptr_wr, rptr_rd;
    logic [2:0] rcnt;       // 0..4

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {IDLE, ACTIVE} tx_state_t;
    tx_state_t          tx_state;
    logic [7:0]         tx_shift;
    logic [7:0]         rx_shift;
    logic [2:0]         bit_cnt;        // 0..7
    logic [15:0]        half_period;    // half period in clk cycles
    logic [15:0]        div_cnt;        // countdown

    // ------------------------------------------------------------
    // Block counter for SPIF
    // ------------------------------------------------------------
    logic [2:0] block_cnt;    // counts transfers inside a block (ICNT+1)

    // ------------------------------------------------------------
    // Bus acknowledge logic
    // ------------------------------------------------------------
    // ack_o is high for exactly one cycle when a bus access is seen
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= (cyc_i && stb_i && !ack_o) ? 1'b1 : 1'b0;
        end
    end

    // ------------------------------------------------------------
    // Register write handling
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg   <= 8'h10;          // reset value, SPE=0
            sper_reg   <= 8'h00;
            spif       <= 1'b0;
            wcol       <= 1'b0;
            // clear FIFOs
            wptr_wr    <= 2'd0;
            wptr_rd    <= 2'd0;
            wcnt       <= 3'd0;
            rptr_wr    <= 2'd0;
            rptr_rd    <= 2'd0;
            rcnt       <= 3'd0;
            // transfer engine idle
            tx_state   <= IDLE;
            sck_o      <= 1'b0;
            mosi_o     <= 1'b0;
            div_cnt    <= 16'd0;
            half_period<= 16'd2;
            block_cnt  <= 3'd0;
        end else begin
            // --------------------
            // Write accesses
            // --------------------
            if (cyc_i && stb_i && we_i) begin
                unique case (adr_i)
                    2'd0: begin // SPCR
                        // MSTR (bit4) always reads 1
                        spcr_reg <= {dat_i[7], dat_i[6], dat_i[5], 1'b1,
                                    dat_i[3], dat_i[2], dat_i[1:0]};
                    end
                    2'd1: begin // SPSR (write clears flags)
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin // SPDR – push into write FIFO
                        if (spcr_reg[6]) begin // core enabled
                            if (wcnt == 4) begin
                                wcol <= 1'b1; // collision
                                // write FIFO contents become unspecified – we simply drop the write
                            end else begin
                                wfifo[wptr_wr] <= dat_i;
                                wptr_wr <= wptr_wr + 2'd1;
                                wcnt    <= wcnt + 3'd1;
                            end
                        end
                    end
                    2'd3: begin // SPER
                        sper_reg <= dat_i;
                    end
                    default: ;
                endcase
            end

            // --------------------
            // Read accesses – dat_o is driven in a separate block
            // --------------------
            // (pop read FIFO on read of SPDR)
            if (cyc_i && stb_i && !we_i && adr_i == 2'd2 && ack_o) begin
                if (rcnt != 0) begin
                    // read data will be taken from FIFO in the dat_o block
                    // pop now
                    rptr_rd <= rptr_rd + 2'd1;
                    rcnt    <= rcnt - 3'd1;
                end
            end

            // --------------------
            // Core enable/disable handling
            // --------------------
            if (!spcr_reg[6]) begin // SPE=0 – disable core
                // abort any ongoing transfer
                tx_state   <= IDLE;
                sck_o      <= 1'b0;
                // clear FIFOs and flags
                wptr_wr    <= 2'd0;
                wptr_rd    <= 2'd0;
                wcnt       <= 3'd0;
                rptr_wr    <= 2'd0;
                rptr_rd    <= 2'd0;
                rcnt       <= 3'd0;
                spif       <= 1'b0;
                wcol       <= 1'b0;
                block_cnt  <= 3'd0;
            end else begin
                // --------------------
                // Transfer start condition
                // --------------------
                if (tx_state == IDLE && wcnt != 0) begin
                    // start a new byte transfer
                    tx_shift   <= wfifo[wptr_rd];
                    wptr_rd    <= wptr_rd + 2'd1;
                    wcnt       <= wcnt - 3'd1;
                    rx_shift   <= 8'd0;
                    bit_cnt    <= 3'd7;
                    // compute half period from rate code
                    unique case ({sper_reg[7:6], spcr_reg[1:0]})
                        4'b0000: half_period <= 16'd1;   // period 2
                        4'b0001: half_period <= 16'd2;   // period 4
                        4'b0010: half_period <= 16'd4;   // period 8
                        4'b0011: half_period <= 16'd16;  // period 32
                        4'b0100: half_period <= 16'd32;  // period 64
                        4'b0101: half_period <= 16'd8;   // period 16
                        4'b0110: half_period <= 16'd64;  // period 128
                        4'b0111: half_period <= 16'd128; // period 256
                        4'b1000: half_period <= 16'd256; // period 512
                        4'b1001: half_period <= 16'd512; // period 1024
                        4'b1010: half_period <= 16'd1024;// period 2048
                        4'b1011: half_period <= 16'd2048;// period 4096
                        default: half_period <= 16'd1;    // safe default
                    endcase
                    div_cnt    <= half_period; // start counting immediately
                    tx_state   <= ACTIVE;
                    // set idle clock level
                    sck_o      <= spcr_reg[3]; // CPOL
                end

                // --------------------
                // Transfer active handling
                // --------------------
                if (tx_state == ACTIVE) begin
                    if (div_cnt == 0) begin
                        // toggle clock
                        sck_o   <= ~sck_o;
                        div_cnt <= half_period;

                        // determine edge type
                        if (sck_o == ~spcr_reg[3]) begin
                            // leading edge just occurred
                            if (spcr_reg[2] == 1'b0) begin
                                // CPHA = 0 : sample MISO on leading edge
                                rx_shift[bit_cnt] <= miso_i;
                            end
                        end else begin
                            // trailing edge just occurred (back to CPOL)
                            if (spcr_reg[2] == 1'b1) begin
                                // CPHA = 1 : sample MISO on trailing edge
                                rx_shift[bit_cnt] <= miso_i;
                            end
                            // after trailing edge prepare next bit
                            if (bit_cnt == 0) begin
                                // transfer complete
                                // push received byte into read FIFO (host guarantees space)
                                rfifo[rptr_wr] <= rx_shift;
                                rptr_wr        <= rptr_wr + 2'd1;
                                rcnt           <= rcnt + 3'd1;

                                // SPIF handling
                                if (block_cnt == sper_reg[7:6]) begin
                                    spif      <= 1'b1;
                                    block_cnt <= 3'd0;
                                end else begin
                                    block_cnt <= block_cnt + 3'd1;
                                end

                                // check for next byte
                                if (wcnt != 0) begin
                                    // start next transfer immediately
                                    tx_shift   <= wfifo[wptr_rd];
                                    wptr_rd    <= wptr_rd + 2'd1;
                                    wcnt       <= wcnt - 3'd1;
                                    rx_shift   <= 8'd0;
                                    bit_cnt    <= 3'd7;
                                    // div_cnt already reloaded above
                                    // sck_o already toggled to CPOL (idle)
                                end else begin
                                    // no more data – go idle
                                    tx_state <= IDLE;
                                    sck_o    <= spcr_reg[3]; // idle level CPOL
                                end
                            end else begin
                                // move to next bit
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end else begin
                        div_cnt <= div_cnt - 16'd1;
                    end
                end

                // ----------------------------------------------------
                // MOSI output (valid during active transfers)
                // ----------------------------------------------------
                if (tx_state == ACTIVE) begin
                    // For CPHA=0 data must be valid before leading edge,
                    // for CPHA=1 data is placed at leading edge.
                    // A simple implementation drives it continuously.
                    mosi_o <= tx_shift[bit_cnt];
                end else begin
                    mosi_o <= 1'b0;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Read data output (dat_o) – registered on ack cycle
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            dat_o <= 8'd0;
        end else begin
            if (cyc_i && stb_i && !we_i && ack_o) begin
                unique case (adr_i)
                    2'd0: begin // SPCR (MSTR bit forced to 1)
                        dat_o <= {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                    end
                    2'd1: begin // SPSR
                        dat_o <= {spif, wcol, 2'b00,
                                 (wcnt == 4) ? 1'b1 : 1'b0, // WFFULL
                                 (wcnt == 0) ? 1'b1 : 1'b0, // WFEMPTY
                                 (rcnt == 4) ? 1'b1 : 1'b0, // RFFULL
                                 (rcnt == 0) ? 1'b1 : 1'b0}; // RFEMPTY
                    end
                    2'd2: begin // SPDR – read from read FIFO (oldest byte)
                        if (rcnt != 0) begin
                            // the FIFO entry to be read was already popped in the
                            // bus‑access block above – we reuse the popped pointer
                            dat_o <= rfifo[rptr_rd];
                        end else begin
                            dat_o <= 8'd0;
                        end
                    end
                    2'd3: begin // SPER
                        dat_o <= sper_res; // defined below
                    end
                    default: dat_o <= 8'd0;
                endcase
            end else begin
                dat_o <= 8'd0; // value irrelevant when ack_o is 0
            end
        end
    end

    // ------------------------------------------------------------
    // Helper continuous assignments
    // ------------------------------------------------------------
    // SPER read output (no special masking)
    logic [7:0] sper_res;
    assign sper_res = sper_reg;

    // Interrupt output (may be delayed by one cycle)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif && spcr_reg[7];
        end
    end

endmodule
