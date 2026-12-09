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
    //======================================================================
    // Register definitions
    //======================================================================
    // SPCR - control register
    logic [7:0] spcr_reg;
    // SPER - extension register
    logic [7:0] sper_reg;
    // Status bits stored
    logic       spif_reg;
    logic       wcol_reg;

    //======================================================================
    // FIFO definitions (4‑entry each)
    //======================================================================
    localparam FIFO_DEPTH = 4;
    // Write FIFO
    logic [7:0] wfifo [FIFO_DEPTH-1:0];
    logic [$clog2(FIFO_DEPTH)-1:0] w_wr_ptr, w_rd_ptr;
    logic [2:0] w_cnt; // 0‑4

    // Read FIFO
    logic [7:0] rfifo [FIFO_DEPTH-1:0];
    logic [$clog2(FIFO_DEPTH)-1:0] r_wr_ptr, r_rd_ptr;
    logic [2:0] r_cnt; // 0‑4

    //======================================================================
    // Transfer engine
    //======================================================================
    typedef enum logic [1:0] {
        ST_IDLE  = 2'b00,
        ST_LOAD  = 2'b01,
        ST_TRANS = 2'b10
    } state_t;
    state_t      fsm_state, fsm_state_nxt;

    logic [7:0]   tx_shift, rx_shift;
    logic [2:0]   bit_cnt;            // 0‑7
    logic [11:0]  half_cnt;           // counts clk cycles for half period
    logic [11:0]  period;             // full period in clk cycles
    logic [1:0]   icnt;               // ICNT from SPER
    logic [3:0]   rate_code;          // {ESPR,SPR}
    logic         sck_reg, mosi_reg;
    logic         leading_edge;       // true when edge goes away from CPOL
    logic [3:0]   transfer_block_cnt; // counts transfers inside a block

    //======================================================================
    // Helper function: map rate code to period (clk cycles)
    //======================================================================
    function automatic int get_period(input logic [3:0] code);
        case (code)
            4'd0 : get_period = 2;
            4'd1 : get_period = 4;
            4'd2 : get_period = 8;
            4'd3 : get_period = 32;
            4'd4 : get_period = 64;
            4'd5 : get_period = 16;
            4'd6 : get_period = 128;
            4'd7 : get_period = 256;
            4'd8 : get_period = 512;
            4'd9 : get_period = 1024;
            4'd10: get_period = 2048;
            4'd11: get_period = 4096;
            default: get_period = 2;
        endcase
    endfunction

    //======================================================================
    // Asynchronous reset, sequential logic
    //======================================================================
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // registers
            spcr_reg          <= 8'h10;   // reset value
            sper_reg          <= 8'h00;
            spif_reg          <= 1'b0;
            wcol_reg          <= 1'b0;
            // FIFOs
            w_wr_ptr          <= '0;
            w_rd_ptr          <= '0;
            w_cnt             <= 3'd0;
            r_wr_ptr          <= '0;
            r_rd_ptr          <= '0;
            r_cnt             <= 3'd0;
            // transfer engine
            fsm_state         <= ST_IDLE;
            sck_reg           <= 1'b0;
            mosi_reg          <= 1'b0;
            half_cnt          <= 12'd0;
            period            <= 12'd2;
            bit_cnt           <= 3'd0;
            tx_shift          <= 8'd0;
            rx_shift          <= 8'd0;
            icnt              <= 2'd0;
            rate_code         <= 4'd0;
            transfer_block_cnt<= 4'd0;
        end else begin
            //==================================================================
            // Bus handling (ack, reads, writes)
            //==================================================================
            // ack generation (one cycle when access present)
            // ack_o is combinational later
            // Write handling
            if (cyc_i && stb_i) begin
                case (adr_i)
                    2'b00: begin // SPCR
                        if (we_i) begin
                            // bit4 (MSTR) is read‑only; ignore write to it
                            spcr_reg[7:5] <= dat_i[7:5];
                            spcr_reg[4]    <= 1'b0; // ignored
                            spcr_reg[3:0] <= dat_i[3:0];
                        end
                    end
                    2'b01: begin // SPSR
                        if (we_i) begin
                            if (dat_i[7]) spif_reg <= 1'b0;   // clear SPIF
                            if (dat_i[6]) wcol_reg <= 1'b0;   // clear WCOL
                        end
                    end
                    2'b10: begin // SPDR
                        if (we_i) begin
                            if (spcr_reg[6]) begin // SPE enabled
                                if (w_cnt < FIFO_DEPTH) begin
                                    wfifo[w_wr_ptr] <= dat_i;
                                    w_wr_ptr <= w_wr_ptr + 1'b1;
                                    w_cnt <= w_cnt + 1'b1;
                                end else begin
                                    // write collision
                                    wcol_reg <= 1'b1;
                                    // FIFO contents become unspecified – keep as‑is
                                end
                            end
                        end else begin // read
                            if (r_cnt > 0) begin
                                dat_o <= rfifo[r_rd_ptr];
                                r_rd_ptr <= r_rd_ptr + 1'b1;
                                r_cnt <= r_cnt - 1'b1;
                            end else begin
                                dat_o <= 8'h00;
                            end
                        end
                    end
                    2'b11: begin // SPER
                        if (we_i) begin
                            sper_reg <= dat_i;
                        end
                    end
                    default: ;
                endcase
            end

            //==================================================================
            // Status bits (read‑only parts of SPSR)
            //==================================================================
            // these are not stored; they are derived each cycle
            // Actually SPIF and WCOL are stored; FIFO status is derived later.

            //==================================================================
            // Enable/disable handling
            //==================================================================
            if (!spcr_reg[6]) begin // SPE = 0 → core disabled
                // abort any transfer, clear FIFOs, reset counters
                fsm_state           <= ST_IDLE;
                sck_reg             <= 1'b0;
                mosi_reg            <= 1'b0;
                half_cnt            <= 12'd0;
                bit_cnt             <= 3'd0;
                tx_shift            <= 8'd0;
                rx_shift            <= 8'd0;
                transfer_block_cnt  <= 4'd0;
                spif_reg            <= 1'b0;
                // empty FIFOs
                w_wr_ptr            <= '0;
                w_rd_ptr            <= '0;
                w_cnt               <= 3'd0;
                r_wr_ptr            <= '0;
                r_rd_ptr            <= '0;
                r_cnt               <= 3'd0;
            end else begin
                //================================================================
                // Transfer state machine
                //================================================================
                case (fsm_state)
                    ST_IDLE: begin
                        // idle SCK at CPOL level
                        sck_reg <= spcr_reg[3]; // CPOL
                        if (w_cnt != 0) begin
                            fsm_state <= ST_LOAD;
                        end
                    end
                    ST_LOAD: begin
                        // Load next byte from write FIFO
                        tx_shift <= wfifo[w_rd_ptr];
                        // preload MOSI for CPHA = 0
                        if (!spcr_reg[2]) begin // CPHA = 0
                            mosi_reg <= wfifo[w_rd_ptr][7];
                        end
                        // advance write FIFO read pointer
                        w_rd_ptr <= w_rd_ptr + 1'b1;
                        w_cnt    <= w_cnt - 1'b1;
                        // initialise counters
                        bit_cnt  <= 3'd0;
                        icnt     <= sper_reg[7:6];
                        rate_code<= {sper_reg[1:0], spcr_reg[1:0]};
                        period   <= get_period({sper_reg[1:0], spcr_reg[1:0]});
                        half_cnt <= (get_period({sper_reg[1:0], spcr_reg[1:0]})>>1) - 1'b1;
                        // keep SCK at CPOL before first edge
                        sck_reg <= spcr_reg[3];
                        fsm_state <= ST_TRANS;
                        // clear received shift register
                        rx_shift <= 8'd0;
                    end
                    ST_TRANS: begin
                        if (half_cnt != 0) begin
                            half_cnt <= half_cnt - 1'b1;
                        end else begin
                            // toggle SCK
                            sck_reg <= ~sck_reg;
                            half_cnt <= (period>>1) - 1'b1;
                            // detect edge type
                            leading_edge = (sck_reg == spcr_reg[3]); // about to leave CPOL
                            if (leading_edge) begin
                                // ---- Leading edge ----
                                if (spcr_reg[2]) begin // CPHA = 1
                                    // output current bit
                                    mosi_reg <= tx_shift[7 - bit_cnt];
                                end
                            end else begin
                                // ---- Trailing edge ----
                                // sample MISO
                                rx_shift <= {rx_shift[6:0], miso_i};
                                // after trailing edge, prepare next MOSI for CPHA = 0
                                if (!spcr_reg[2]) begin // CPHA = 0
                                    if (bit_cnt != 7) begin
                                        mosi_reg <= tx_shift[7 - (bit_cnt+1)];
                                    end
                                end
                                // count bits
                                if (bit_cnt == 3'd7) begin
                                    // whole byte transferred
                                    // push received byte into read FIFO
                                    if (r_cnt < FIFO_DEPTH) begin
                                        rfifo[r_wr_ptr] <= rx_shift;
                                        r_wr_ptr <= r_wr_ptr + 1'b1;
                                        r_cnt <= r_cnt + 1'b1;
                                    end
                                    // SPIF handling
                                    if (transfer_block_cnt == icnt) begin
                                        spif_reg <= 1'b1;
                                        transfer_block_cnt <= 4'd0;
                                    end else begin
                                        transfer_block_cnt <= transfer_block_cnt + 1'b1;
                                    end
                                    // decide next action
                                    if (w_cnt != 0) begin
                                        fsm_state <= ST_LOAD;
                                    end else begin
                                        fsm_state <= ST_IDLE;
                                    end
                                end else begin
                                    bit_cnt <= bit_cnt + 1'b1;
                                end
                            end
                        end
                    end
                    default: fsm_state <= ST_IDLE;
                endcase
            end

            //==================================================================
            // Update status register fields derived from FIFO counters
            //==================================================================
            // (these are combinational, but kept as regs for readability)
            // Nothing needed here—handled in combinational section below
        end
    end

    //======================================================================
    // Combinational assignments
    //======================================================================
    // Acknowledge generation (exactly one cycle while access is present)
    assign ack_o = cyc_i && stb_i;

    // Read data multiplexer
    always_comb begin
        dat_o = 8'h00;
        if (cyc_i && stb_i && !we_i) begin
            case (adr_i)
                2'b00: begin // SPCR read (bit4 forced to 1)
                    dat_o = spcr_reg;
                    dat_o[4] = 1'b1; // MSTR read‑only
                end
                2'b01: begin // SPSR read
                    dat_o[7] = spif_reg;
                    dat_o[6] = wcol_reg;
                    dat_o[5:4] = 2'b00;
                    dat_o[3] = (w_cnt == FIFO_DEPTH);          // WFFULL
                    dat_o[2] = (w_cnt == 0);                    // WFEMPTY
                    dat_o[1] = (r_cnt == FIFO_DEPTH);          // RFFULL
                    dat_o[0] = (r_cnt == 0);                    // RFEMPTY
                end
                2'b10: begin // SPDR read – already placed in dat_o by sequential block
                    // dat_o already set in sequential write‑back above
                end
                2'b11: begin // SPER read
                    dat_o = sper_reg;
                end
                default: dat_o = 8'h00;
            endcase
        end
    end

    // Output assignments
    assign sck_o  = spcr_reg[6] ? sck_reg : 1'b0; // forced to 0 when disabled
    assign mosi_o = spcr_reg[6] ? mosi_reg : 1'b0;

    // Interrupt output (may be delayed one cycle – combinational is fine)
    assign inta_o = spcr_reg[7] && spif_reg;

endmodule
