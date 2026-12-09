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
    // -------------------------------------------------------------
    //  Register definitions
    // -------------------------------------------------------------
    logic [7:0] spcr;                      // control register
    logic [7:0] sper;                      // extension register
    logic       spif;                      // interrupt flag
    logic       wcol;                      // write‑collision flag

    // -------------------------------------------------------------
    //  FIFO implementation – 4 entries each
    // -------------------------------------------------------------
    localparam int FIFO_W = 4;
    localparam int FIFO_R = 4;
    // write FIFO
    logic [7:0] w_fifo_mem [0:FIFO_W-1];
    logic [$clog2(FIFO_W)-1:0] w_wr_ptr, w_rd_ptr;
    logic [2:0] w_cnt;                    // 0‑4
    // read FIFO
    logic [7:0] r_fifo_mem [0:FIFO_R-1];
    logic [$clog2(FIFO_R)-1:0] r_wr_ptr, r_rd_ptr;
    logic [2:0] r_cnt;                    // 0‑4

    // -------------------------------------------------------------
    //  Bus request / acknowledge handling
    // -------------------------------------------------------------
    logic request;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)               request <= 1'b0;
        else if (cyc_i && stb_i && !request) request <= 1'b1;
        else                      request <= 1'b0;
    end
    assign ack_o = request;

    // -------------------------------------------------------------
    //  Write / Read strobes
    // -------------------------------------------------------------
    logic write_stb; assign write_stb = request && we_i;
    logic read_stb; assign read_stb = request && !we_i;

    // -------------------------------------------------------------
    //  Register write handling
    // -------------------------------------------------------------
    // helpers
    logic [1:0] icnt_val; assign icnt_val = sper[7:6];                // block size = icnt + 1
    logic [3:0] rate_code; assign rate_code = {sper[1:0], spcr[1:0]};   // {ESPR,SPR}

    // reset values
    localparam [7:0] SPCR_RST = 8'h10;
    localparam [7:0] SPER_RST = 8'h00;

    // asynchronous reset (active‑low)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= SPCR_RST;
            sper   <= SPER_RST;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            // FIFOs cleared
            w_wr_ptr <= '0; w_rd_ptr <= '0; w_cnt <= '0;
            r_wr_ptr <= '0; r_rd_ptr <= '0; r_cnt <= '0;
        end else begin
            // ------- register writes -------
            if (write_stb) begin
                unique case (adr_i)
                    2'b00: begin                 // SPCR
                        // bit4 (MSTR) always reads 1
                        spcr <= {dat_i[7], dat_i[6], dat_i[5], 1'b1, dat_i[3:0]};
                    end
                    2'b01: begin                 // SPSR – clear flags
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'b10: begin                 // SPDR – write FIFO
                        if (spcr[6]) begin      // SPE = 1 – core enabled
                            if (w_cnt == FIFO_W) begin
                                wcol <= 1'b1;                 // write collision
                            end else begin
                                w_fifo_mem[w_wr_ptr] <= dat_i;
                                w_wr_ptr <= w_wr_ptr + 1'b1;
                                w_cnt    <= w_cnt + 1'b1;
                            end
                        end
                    end
                    2'b11: begin                 // SPER
                        sper <= dat_i;
                    end
                endcase
            end
            // ------- register reads – pop from read FIFO -------
            if (read_stb && adr_i == 2'b10 && r_cnt != 0) begin
                // pop oldest byte
                r_rd_ptr <= r_rd_ptr + 1'b1;
                r_cnt    <= r_cnt - 1'b1;
            end
            // ------- FIFO state when core disabled -------
            if (!spcr[6]) begin               // SPE = 0
                // clear FIFOs, flags, abort transfer
                w_wr_ptr <= '0; w_rd_ptr <= '0; w_cnt <= '0;
                r_wr_ptr <= '0; r_rd_ptr <= '0; r_cnt <= '0;
                spif     <= 1'b0;
                wcol     <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------
    //  Register read data (combinational)
    // -------------------------------------------------------------
    assign dat_o = (read_stb) ? (
        (adr_i == 2'b00) ? {spcr[7], spcr[6], spcr[5], 1'b1, spcr[3:0]} :
        (adr_i == 2'b01) ? {spif, wcol, 2'b00,
                             (w_cnt == FIFO_W), (w_cnt == 0),
                             (r_cnt == FIFO_R), (r_cnt == 0)} :
        (adr_i == 2'b10) ? r_fifo_mem[r_rd_ptr] :
        (adr_i == 2'b11) ? sper : 8'hxx
    ) : 8'hxx;

    // -------------------------------------------------------------
    //  SPI clock period generation (lookup table)
    // -------------------------------------------------------------
    logic [15:0] period_cycles;
    always_comb begin
        unique case (rate_code)
            4'b0000: period_cycles = 16'd2;
            4'b0001: period_cycles = 16'd4;
            4'b0010: period_cycles = 16'd8;
            4'b0011: period_cycles = 16'd32;
            4'b0100: period_cycles = 16'd64;
            4'b0101: period_cycles = 16'd16;
            4'b0110: period_cycles = 16'd128;
            4'b0111: period_cycles = 16'd256;
            4'b1000: period_cycles = 16'd512;
            4'b1001: period_cycles = 16'd1024;
            4'b1010: period_cycles = 16'd2048;
            4'b1011: period_cycles = 16'd4096;
            default: period_cycles = 16'd2;
        endcase
    end
    wire [15:0] half_period = period_cycles >> 1;

    // -------------------------------------------------------------
    //  SPI master state machine
    // -------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE,
        S_ACTIVE
    } spi_state_t;

    spi_state_t    spi_state;
    logic [2:0]    bit_cnt;          // 0‑7
    logic [7:0]    tx_shift;
    logic [7:0]    rx_shift;
    logic [15:0]   clk_div_cnt;      // counts clk_i cycles for half‑period
    logic          leading_edge;    // 1 = leading, 0 = trailing
    logic [2:0]    block_cnt;        // counts transfers in current block

    // initialise
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spi_state    <= S_IDLE;
            sck_o        <= 1'b0;
            mosi_o       <= 1'b0;
            tx_shift     <= 8'h00;
            rx_shift     <= 8'h00;
            bit_cnt      <= 3'd0;
            clk_div_cnt  <= 16'd0;
            leading_edge <= 1'b0;
            block_cnt    <= 3'd0;
        end else begin
            // default sck stays at CPOL when idle
            if (!spcr[6]) begin               // SPE = 0
                spi_state   <= S_IDLE;
                sck_o       <= 1'b0;
                mosi_o      <= 1'b0;
                clk_div_cnt <= 16'd0;
            end else begin
                unique case (spi_state)
                    S_IDLE: begin
                        // start a transfer if data available
                        if (w_cnt != 0) begin
                            // load next byte from write FIFO
                            tx_shift      <= w_fifo_mem[w_rd_ptr];
                            w_rd_ptr      <= w_rd_ptr + 1'b1;
                            w_cnt         <= w_cnt - 1'b1;
                            bit_cnt       <= 3'd0;
                            // initialise sck to idle level (CPOL)
                            sck_o         <= spcr[3];
                            // MOSI arrangement based on CPHA
                            if (spcr[2] == 1'b0)               // CPHA = 0
                                mosi_o <= w_fifo_mem[w_rd_ptr][7];
                            else                               // CPHA = 1
                                mosi_o <= 1'b0;                // will be set on leading edge
                            clk_div_cnt   <= 16'd0;
                            leading_edge  <= 1'b0;             // next toggle will be leading
                            spi_state     <= S_ACTIVE;
                        end else begin
                            // no data – keep sck at CPOL
                            sck_o <= spcr[3];
                        end
                    end
                    S_ACTIVE: begin
                        // generate half‑period toggles
                        if (clk_div_cnt == half_period - 1) begin
                            clk_div_cnt <= 16'd0;
                            // toggle sck
                            sck_o <= ~sck_o;
                            // update edge type
                            leading_edge <= ~leading_edge;
                            // ---- actions on edges ----
                            if (leading_edge) begin
                                // ---- leading edge ----
                                if (spcr[2]) begin                     // CPHA = 1 : data changes here
                                    mosi_o <= tx_shift[7-bit_cnt];
                                end
                            end else begin
                                // ---- trailing edge (back to idle) ----
                                // sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                                // change MOSI for next bit if CPHA = 0
                                if (!spcr[2]) begin                    // CPHA = 0
                                    if (bit_cnt < 3'd7)
                                        mosi_o <= tx_shift[7-(bit_cnt+1)];
                                end
                                // advance bit counter or finish transfer
                                if (bit_cnt == 3'd7) begin
                                    // transfer complete
                                    // push received byte to read FIFO
                                    if (r_cnt != FIFO_R) begin
                                        r_fifo_mem[r_wr_ptr] <= rx_shift;
                                        r_wr_ptr <= r_wr_ptr + 1'b1;
                                        r_cnt    <= r_cnt + 1'b1;
                                    end
                                    // block counter for SPIF
                                    if (block_cnt == icnt_val) begin
                                        spif      <= 1'b1;
                                        block_cnt <= 3'd0;
                                    end else begin
                                        block_cnt <= block_cnt + 1'b1;
                                    end
                                    // decide next state
                                    if (w_cnt != 0) begin
                                        // start next transfer immediately (no idle gap)
                                        tx_shift     <= w_fifo_mem[w_rd_ptr];
                                        w_rd_ptr    <= w_rd_ptr + 1'b1;
                                        w_cnt       <= w_cnt - 1'b1;
                                        bit_cnt     <= 3'd0;
                                        // set MOSI for next byte (CPHA dependent)
                                        if (spcr[2] == 1'b0)
                                            mosi_o <= w_fifo_mem[w_rd_ptr][7];
                                        // keep sck at idle level after this trailing edge
                                        // next toggle will be leading edge of next byte
                                        leading_edge <= 1'b0;
                                    end else begin
                                        // no more data – go idle
                                        spi_state   <= S_IDLE;
                                        sck_o       <= spcr[3];
                                    end
                                end else begin
                                    bit_cnt <= bit_cnt + 1'b1;
                                end
                            end
                        end else begin
                            clk_div_cnt <= clk_div_cnt + 1'b1;
                        end
                    end
                    default: spi_state <= S_IDLE;
                endcase
            end
        end
    end

    // -------------------------------------------------------------
    //  Status flags
    // -------------------------------------------------------------
    wire w_full  = (w_cnt == FIFO_W);
    wire w_empty = (w_cnt == 0);
    wire r_full  = (r_cnt == FIFO_R);
    wire r_empty = (r_cnt == 0);

    // -------------------------------------------------------------
    //  Interrupt output (may be delayed one cycle)
    // -------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else        inta_o <= spif & spcr[7];
    end

endmodule
