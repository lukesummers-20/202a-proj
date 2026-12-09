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
    typedef enum logic [1:0] {
        IDLE,
        TRANSFER,
        WAIT_HALF
    } state_t;

    // SPCR bits
    logic [7:0] spcr_reg;
    // SPER bits
    logic [7:0] sper_reg;

    // Status flags
    logic       spif_reg;
    logic       wcol_reg;

    // FIFO definitions
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W  = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0] w_fifo [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] w_wr_ptr, w_rd_ptr;
    logic [2:0]            w_cnt; // 0..4

    // Read FIFO
    logic [7:0] r_fifo [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] r_wr_ptr, r_rd_ptr;
    logic [2:0]            r_cnt; // 0..4

    // Transfer control
    state_t                cur_state, nxt_state;
    logic [7:0]           tx_shift;
    logic [7:0]           rx_shift;
    logic [2:0]            bit_cnt;        // counts bits 0..7
    logic [31:0]           clk_div_cnt;    // counts clk cycles for half period
    logic [31:0]           half_period;    // half period in clk cycles
    logic                  sck_int;        // internal sck before polarity
    logic                  sck_edge;       // 1 = toggle this cycle

    // Transfer block counter for SPIF
    logic [2:0]            tr_block_cnt;   // up to 7 (ICNT max 3)
    logic [1:0]            icnt;           // from SPER[7:6]

    // ------------------------------------------------------------
    // Asynchronous reset and register init
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg      <= 8'h10;   // SPE=0, SPIE=0, ... MSTR=1 forced later
            sper_reg      <= 8'h00;
            spif_reg      <= 1'b0;
            wcol_reg      <= 1'b0;
            w_wr_ptr      <= '0;
            w_rd_ptr      <= '0;
            w_cnt         <= 3'd0;
            r_wr_ptr      <= '0;
            r_rd_ptr      <= '0;
            r_cnt         <= 3'd0;
            cur_state     <= IDLE;
            sck_o         <= 1'b0;
            sck_int       <= 1'b0;
            mosi_o        <= 1'b0;
            tx_shift      <= 8'h00;
            rx_shift      <= 8'h00;
            bit_cnt       <= 3'd0;
            clk_div_cnt   <= 32'd0;
            half_period   <= 32'd1;   // default to period 2 cycles
            tr_block_cnt  <= 3'd0;
        end else begin
            // --------------------------------------------------------
            // Bus handling (writes)
            // --------------------------------------------------------
            // Write to SPCR
            if (cyc_i && stb_i && we_i && adr_i == 2'd0) begin
                spcr_reg <= dat_i;
                // SPE deassert fast handling
                if (dat_i[6] == 1'b0) begin
                    // core disabled: clear flags and FIFOs
                    spif_reg      <= 1'b0;
                    wcol_reg      <= 1'b0;
                    w_wr_ptr      <= '0;
                    w_rd_ptr      <= '0;
                    w_cnt         <= 3'd0;
                    r_wr_ptr      <= '0;
                    r_rd_ptr      <= '0;
                    r_cnt         <= 3'd0;
                    cur_state     <= IDLE;
                    sck_o         <= 1'b0;
                    sck_int       <= 1'b0;
                    mosi_o        <= 1'b0;
                end
            end
            // Write to SPER
            if (cyc_i && stb_i && we_i && adr_i == 2'd3) begin
                sper_reg <= dat_i;
            end
            // Write to SPSR (clear flags)
            if (cyc_i && stb_i && we_i && adr_i == 2'd1) begin
                if (dat_i[7]) spif_reg <= 1'b0;
                if (dat_i[6]) wcol_reg <= 1'b0;
            end
            // Write to SPDR (push to write FIFO)
            if (cyc_i && stb_i && we_i && adr_i == 2'd2) begin
                if (spcr_reg[6]) begin // SPE enabled
                    if (w_cnt < FIFO_DEPTH) begin
                        w_fifo[w_wr_ptr] <= dat_i;
                        w_wr_ptr <= w_wr_ptr + 1'b1;
                        w_cnt    <= w_cnt + 1'b1;
                    end else begin
                        wcol_reg <= 1'b1;
                    end
                end
                // if SPE disabled, ignore write
            end

            // --------------------------------------------------------
            // Bus handling (reads)
            // --------------------------------------------------------
            // Read registers: dat_o driven combinationally later

            // --------------------------------------------------------
            // Update mode parameters (clock divider)
            // --------------------------------------------------------
            // Build 4‑bit rate code: {ESPR, SPR}
            logic [3:0] rate_code;
            rate_code = {sper_reg[1:0], spcr_reg[1:0]};

            // Compute half period based on spec table
            case (rate_code)
                4'd0  : half_period = 1;   // period 2
                4'd1  : half_period = 2;   // period 4
                4'd2  : half_period = 4;   // period 8
                4'd3  : half_period = 16;  // period 32
                4'd4  : half_period = 32;  // period 64
                4'd5  : half_period = 8;   // period 16
                4'd6  : half_period = 64;  // period 128
                4'd7  : half_period = 128; // period 256
                4'd8  : half_period = 256; // period 512
                4'd9  : half_period = 512; // period 1024
                4'd10 : half_period = 1024;// period 2048
                4'd11 : half_period = 2048;// period 4096
                default: half_period = 1; // unused codes treated as fastest
            endcase

            // Capture ICNT
            icnt = sper_reg[7:6];

            // --------------------------------------------------------
            // Transfer state machine
            // --------------------------------------------------------
            cur_state <= nxt_state;

            // Clock divider handling
            if (sck_edge) begin
                // Toggle internal sck
                sck_int   <= ~sck_int;
                // Produce output with polarity
                sck_o     <= (spcr_reg[3]) ? ~sck_int : sck_int; // CPOL = spcr_reg[3]
            end

            // Divider count
            if (cur_state == IDLE) begin
                clk_div_cnt <= 32'd0;
            end else if (clk_div_cnt == half_period-1) begin
                clk_div_cnt <= 32'd0;
                sck_edge    <= 1'b1;
            end else begin
                clk_div_cnt <= clk_div_cnt + 1'b1;
                sck_edge    <= 1'b0;
            end

            // Data handling on edges
            if (cur_state == TRANSFER && sck_edge) begin
                // Detect leading/trailing using sck_int after toggle
                // sck_int == 1 means we are at opposite of CPOL (active edge)
                // Define leading edge as transition from idle (CPOL) to !CPOL
                if (sck_int == 1'b1) begin // leading edge
                    if (spcr_reg[2] == 1'b0) begin // CPHA = 0: sample MOSI on leading, shift out on trailing
                        // MOSI already set before this edge
                        // Sample MISO now
                        rx_shift <= {rx_shift[6:0], miso_i};
                    end else begin // CPHA = 1: shift out on leading edge
                        // Output next MOSI bit
                        mosi_o <= tx_shift[7];
                        // Sample MISO later on trailing edge
                    end
                end else begin // trailing edge
                    if (spcr_reg[2] == 1'b0) begin // CPHA = 0: shift out on trailing edge
                        // Output next MOSI bit
                        mosi_o <= tx_shift[7];
                        // Shift TX register
                        tx_shift <= {tx_shift[6:0], 1'b0};
                    end else begin // CPHA = 1: sample MISO on trailing edge
                        rx_shift <= {rx_shift[6:0], miso_i};
                        // Shift TX register after output
                        tx_shift <= {tx_shift[6:0], 1'b0};
                    end
                    // Bit counter decrement
                    bit_cnt <= bit_cnt - 1'b1;
                end
            end

            // Transfer completion
            if (cur_state == TRANSFER && bit_cnt == 3'd0 && sck_edge && sck_int == 1'b0) begin
                // All bits transferred; push received byte to read FIFO
                if (r_cnt < FIFO_DEPTH) begin
                    r_fifo[r_wr_ptr] <= rx_shift;
                    r_wr_ptr <= r_wr_ptr + 1'b1;
                    r_cnt    <= r_cnt + 1'b1;
                end
                // Update block counter for SPIF
                if (tr_block_cnt == icnt) begin
                    spif_reg     <= 1'b1;
                    tr_block_cnt <= 3'd0;
                end else begin
                    tr_block_cnt <= tr_block_cnt + 1'b1;
                end
                // Prepare for next byte if any
                if (w_cnt != 3'd0 && spcr_reg[6]) begin
                    // load next byte
                    tx_shift <= w_fifo[w_rd_ptr];
                    w_rd_ptr <= w_rd_ptr + 1'b1;
                    w_cnt    <= w_cnt - 1'b1;
                    bit_cnt  <= 3'd7; // will count down to 0 (8 bits)
                end else begin
                    // No more data, go idle
                end
            end

            // State transitions
            nxt_state = cur_state;
            case (cur_state)
                IDLE: begin
                    if (spcr_reg[6] && w_cnt != 3'd0) begin
                        // start transfer
                        tx_shift <= w_fifo[w_rd_ptr];
                        w_rd_ptr <= w_rd_ptr + 1'b1;
                        w_cnt    <= w_cnt - 1'b1;
                        bit_cnt  <= 3'd7; // 8 bits total
                        rx_shift <= 8'h00;
                        // ensure MOSI is ready for first bit (depends on CPHA)
                        if (spcr_reg[2]) // CPHA=1 shift out on leading edge; set now
                            mosi_o <= w_fifo[w_rd_ptr][7];
                        else
                            mosi_o <= w_fifo[w_rd_ptr][7]; // also pre‑load
                        nxt_state <= TRANSFER;
                    end
                end
                TRANSFER: begin
                    if (bit_cnt == 3'd0 && sck_edge && sck_int == 1'b0) begin
                        // transfer finished, decide next
                        if (spcr_reg[6] && w_cnt != 3'd0) begin
                            // load next byte (already done in completion block)
                            nxt_state <= TRANSFER;
                        end else begin
                            nxt_state <= IDLE;
                        end
                    end
                end
                default: nxt_state <= IDLE;
            endcase

            // Interrupt output (may be delayed by one cycle)
            inta_o <= spif_reg && spcr_reg[7];
        end
    end

    // ------------------------------------------------------------
    // Bus read data path (combinational)
    // ------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        if (cyc_i && stb_i && !we_i) begin
            unique case (adr_i)
                2'd0: begin
                    // SPCR read, force MSTR bit[4]=1
                    dat_o = {spcr_reg[7:5], 1'b1, spcr_reg[3:0]};
                end
                2'd1: begin
                    // SPSR
                    dat_o = {
                        spif_reg,          // Bit7
                        wcol_reg,          // Bit6
                        1'b0, 1'b0,        // Bits5-4
                        (w_cnt == FIFO_DEPTH), // WFFULL bit3
                        (w_cnt == 3'd0),       // WFEMPTY bit2
                        (r_cnt == FIFO_DEPTH), // RFFULL bit1
                        (r_cnt == 3'd0)        // RFEMPTY bit0
                    };
                end
                2'd2: begin
                    // SPDR read oldest byte from read FIFO
                    if (r_cnt != 3'd0) begin
                        dat_o = r_fifo[r_rd_ptr];
                    end else begin
                        dat_o = 8'h00;
                    end
                end
                2'd3: begin
                    // SPER read
                    dat_o = sper_reg;
                end
                default: dat_o = 8'h00;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Pop read FIFO on read access (sequential)
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            r_rd_ptr <= '0;
        end else begin
            if (cyc_i && stb_i && !we_i && adr_i == 2'd2 && r_cnt != 3'd0) begin
                r_rd_ptr <= r_rd_ptr + 1'b1;
                r_cnt    <= r_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Bus acknowledge (single cycle)
    // ------------------------------------------------------------
    assign ack_o = cyc_i && stb_i;

endmodule
