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
    // -----------------------------------------------------------------
    // Bus acknowledge (one‑cycle pulse)
    // -----------------------------------------------------------------
    logic ack_d;
    assign ack_o = cyc_i && stb_i && !ack_d;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            ack_d <= 1'b0;
        else
            ack_d <= (cyc_i && stb_i) ? ack_o : 1'b0;
    end

    // -----------------------------------------------------------------
    // Register definitions
    // -----------------------------------------------------------------
    // SPCR
    logic [7:0] spcr_q, spcr_d;
    // Bits: 7 SPIE, 6 SPE, 5 RESV, 4 MSTR(always 1), 3 CPOL, 2 CPHA, 1:0 SPR
    // Reset = 0x10
    // SPER
    logic [7:0] sper_q, sper_d;
    // Bits: 7:6 ICNT, 5:2 RESV, 1:0 ESPR
    // Reset = 0x00
    // SPSR (status, read‑only except clear bits)
    logic       spif_q, wcol_q;
    // Write FIFO status flags (full/empty) are derived from FIFO count
    // Read FIFO status flags are derived similarly

    // -----------------------------------------------------------------
    // Write FIFO (4‑entry)
    // -----------------------------------------------------------------
    typedef struct packed {
        logic [7:0] data;
    } fifo_entry_t;

    fifo_entry_t   wfifo_mem [0:3];
    logic [1:0]    wfifo_wr_ptr, wfifo_rd_ptr;
    logic [2:0]    wfifo_cnt; // 0‑4

    // Read FIFO (4‑entry)
    fifo_entry_t   rfifo_mem [0:3];
    logic [1:0]    rfifo_wr_ptr, rfifo_rd_ptr;
    logic [2:0]    rfifo_cnt; // 0‑4

    // -----------------------------------------------------------------
    // Transfer engine
    // -----------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE  = 2'd0,
        LOAD  = 2'd1,
        TRANS = 2'd2
    } state_t;

    state_t        cur_state, nxt_state;

    // Shift registers
    logic [7:0]    shift_out_q, shift_out_d; // MOSI shift
    logic [7:0]    shift_in_q,  shift_in_d;  // MISO shift

    // Bit counter (0‑7)
    logic [2:0]    bit_cnt_q, bit_cnt_d;

    // Timer for half‑period of sck_o
    logic [11:0]  half_cnt_q, half_cnt_d; // up to 2048/2 = 1024

    // Transfer block counter for SPIF
    logic [1:0]    icnt_q; // current ICNT value (from SPER[7:6])
    logic [2:0]    blk_cnt_q, blk_cnt_d; // counts remaining transfers in block (0‑3)

    // Control signals
    logic          start_transfer;
    logic          end_of_byte;
    logic          sck_toggle; // when true we toggle sck_o

    // -----------------------------------------------------------------
    // Combinational helpers
    // -----------------------------------------------------------------
    // Rate code translation
    function automatic logic [11:0] period_cycles (input logic [3:0] code);
        case (code)
            4'd0 : period_cycles = 12'd2;
            4'd1 : period_cycles = 12'd4;
            4'd2 : period_cycles = 12'd8;
            4'd3 : period_cycles = 12'd32;
            4'd4 : period_cycles = 12'd64;
            4'd5 : period_cycles = 12'd16;
            4'd6 : period_cycles = 12'd128;
            4'd7 : period_cycles = 12'd256;
            4'd8 : period_cycles = 12'd512;
            4'd9 : period_cycles = 12'd1024;
            4'd10: period_cycles = 12'd2048;
            4'd11: period_cycles = 12'd4096;
            default: period_cycles = 12'd2; // never used codes
        endcase
    endfunction

    // Combine SPR (SPCR[1:0]) and ESPR (SPER[1:0]) to form 4‑bit rate code
    logic [3:0] rate_code;
    assign rate_code = {sper_q[1:0], spcr_q[1:0]};
    logic [11:0] period;
    assign period = period_cycles(rate_code);
    // half period length = period/2 (must be integer)
    logic [11:0] half_period;
    assign half_period = period >> 1;

    // -----------------------------------------------------------------
    // FIFO write logic
    // -----------------------------------------------------------------
    // Write to Write FIFO (SPDR write)
    logic wfifo_push;
    logic wfifo_pop; // consumed by transfer engine
    logic wfifo_full, wfifo_empty;
    assign wfifo_full  = (wfifo_cnt == 3'd4);
    assign wfifo_empty = (wfifo_cnt == 3'd0);

    // Write to Read FIFO (transfer complete)
    logic rfifo_push;
    logic rfifo_pop; // on SPDR read
    logic rfifo_full, rfifo_empty;
    assign rfifo_full  = (rfifo_cnt == 3'd4);
    assign rfifo_empty = (rfifo_cnt == 3'd0);

    // -----------------------------------------------------------------
    // Register write handling (when ack_o && we_i)
    // -----------------------------------------------------------------
    always_comb begin
        // default: keep values
        spcr_d = spcr_q;
        sper_d = sper_q;
        wfifo_push = 1'b0;
        rfifo_pop = 1'b0;
        // default clear flags
        wcol_q = wcol_q;
        // -------------------------------------------------------------
        if (ack_o && we_i) begin
            unique case (adr_i)
                2'd0: begin // SPCR
                    spcr_d = dat_i;
                    spcr_d[4] = 1'b1; // MSTR hard‑wired to 1
                end
                2'd1: begin // SPSR – only clear bits
                    if (dat_i[7]) spif_q = 1'b0;
                    if (dat_i[6]) wcol_q = 1'b0;
                    // other bits ignored
                end
                2'd2: begin // SPDR – write byte to write FIFO
                    if (spcr_q[6]) begin // SPE=1 enables core
                        if (!wfifo_full) begin
                            wfifo_push = 1'b1;
                        end else begin
                            wcol_q = 1'b1; // set write‑collision flag
                        end
                    end
                end
                2'd3: begin // SPER
                    sper_d = dat_i;
                end
                default: ;
            endcase
        end
    end

    // -----------------------------------------------------------------
    // Register read data multiplexing
    // -----------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        unique case (adr_i)
            2'd0: dat_o = {spcr_q[7:5], 1'b1, spcr_q[3:0]}; // bit4 forced 1
            2'd1: begin
                dat_o[7] = spif_q;
                dat_o[6] = wcol_q;
                dat_o[5:4] = 2'b00;
                dat_o[3] = wfifo_full;
                dat_o[2] = wfifo_empty;
                dat_o[1] = rfifo_full;
                dat_o[0] = rfifo_empty;
            end
            2'd2: begin
                if (!rfifo_empty) dat_o = rfifo_mem[rfifo_rd_ptr].data;
                else               dat_o = 8'h00;
            end
            2'd3: dat_o = sper_q;
            default: dat_o = 8'h00;
        endcase
    end

    // -----------------------------------------------------------------
    // FIFO sequential updates
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wfifo_wr_ptr <= 2'd0;
            wfifo_rd_ptr <= 2'd0;
            wfifo_cnt    <= 3'd0;
            rfifo_wr_ptr <= 2'd0;
            rfifo_rd_ptr <= 2'd0;
            rfifo_cnt    <= 3'd0;
        end else begin
            // Write FIFO push
            if (wfifo_push) begin
                wfifo_mem[wfifo_wr_ptr].data <= dat_i;
                wfifo_wr_ptr <= wfifo_wr_ptr + 2'd1;
                wfifo_cnt    <= wfifo_cnt + 3'd1;
            end
            // Write FIFO pop (when transfer engine consumes a byte)
            if (wfifo_pop) begin
                wfifo_rd_ptr <= wfifo_rd_ptr + 2'd1;
                wfifo_cnt    <= wfifo_cnt - 3'd1;
            end
            // Read FIFO push (transfer complete)
            if (rfifo_push) begin
                rfifo_mem[rfifo_wr_ptr].data <= shift_in_q;
                rfifo_wr_ptr <= rfifo_wr_ptr + 2'd1;
                rfifo_cnt    <= rfifo_cnt + 3'd1;
            end
            // Read FIFO pop (host reads SPDR)
            if (rfifo_pop) begin
                rfifo_rd_ptr <= rfifo_rd_ptr + 2'd1;
                rfifo_cnt    <= rfifo_cnt - 3'd1;
            end
        end
    end

    // -----------------------------------------------------------------
    // Transfer engine state machine
    // -----------------------------------------------------------------
    // Determine start condition
    assign start_transfer = (spcr_q[6] && !wfifo_empty && (cur_state == IDLE));

    always_comb begin
        nxt_state = cur_state;
        wfifo_pop = 1'b0;
        rfifo_push = 1'b0;
        shift_out_d = shift_out_q;
        shift_in_d  = shift_in_q;
        bit_cnt_d   = bit_cnt_q;
        half_cnt_d  = half_cnt_q;
        sck_o       = sck_o; // default retain
        mosi_o      = mosi_o;
        end_of_byte = 1'b0;
        sck_toggle  = 1'b0;

        case (cur_state)
            IDLE: begin
                if (start_transfer) begin
                    nxt_state = LOAD;
                end
                // Force idle level for sck_o
                sck_o = spcr_q[3]; // CPOL
            end
            LOAD: begin
                // Load next byte from write FIFO into shift register
                shift_out_d = wfifo_mem[wfifo_rd_ptr].data;
                shift_in_d  = 8'd0;
                bit_cnt_d   = 3'd0;
                // Prepare MOSI for first bit (CPHA=0 needs it before first leading edge)
                if (!spcr_q[2]) // CPHA == 0
                    mosi_o = shift_out_d[7];
                else
                    mosi_o = 1'b0; // undefined until first leading edge
                // Initialise timer
                half_cnt_d = half_period - 1;
                nxt_state  = TRANS;
                // Pop byte from write FIFO
                wfifo_pop = 1'b1;
            end
            TRANS: begin
                // Timer counts half periods
                if (half_cnt_q == 0) begin
                    // Toggle sck_o
                    sck_o      = ~sck_o;
                    sck_toggle = 1'b1;
                    half_cnt_d = half_period - 1;

                    // Detect leading vs trailing edge
                    if (sck_o == ~spcr_q[3]) begin // just toggled to leading edge
                        // Leading edge actions
                        if (spcr_q[2]) begin // CPHA == 1, output MOSI now
                            mosi_o = shift_out_q[7];
                        end
                        if (!spcr_q[2]) begin // CPHA == 0, sample MISO here
                            shift_in_d = {shift_in_q[6:0], miso_i};
                        end
                    end else begin // trailing edge (back to CPOL)
                        // Trailing edge actions
                        if (spcr_q[2]) begin // CPHA == 1, sample MISO here
                            shift_in_d = {shift_in_q[6:0], miso_i};
                        end
                        // Shift MOSI for next bit (both modes shift after trailing)
                        shift_out_d = {shift_out_q[6:0], 1'b0};
                        // Update MOSI for CPHA=0 (bit ready before next leading)
                        if (!spcr_q[2]) begin
                            mosi_o = shift_out_d[7];
                        end
                        // Increment bit counter
                        bit_cnt_d = bit_cnt_q + 3'd1;
                        if (bit_cnt_q == 3'd7) begin
                            end_of_byte = 1'b1;
                        end
                    end
                end else begin
                    half_cnt_d = half_cnt_q - 1;
                end
            end
            default: nxt_state = IDLE;
        endcase
    end

    // -----------------------------------------------------------------
    // Sequential update of engine state & related registers
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            cur_state   <= IDLE;
            shift_out_q <= 8'd0;
            shift_in_q  <= 8'd0;
            bit_cnt_q   <= 3'd0;
            half_cnt_q  <= 12'd0;
            sck_o       <= 1'b0;
            mosi_o      <= 1'b0;
            spif_q      <= 1'b0;
            icnt_q      <= 2'd0;
            blk_cnt_q   <= 3'd0;
        end else begin
            cur_state   <= nxt_state;
            shift_out_q <= shift_out_d;
            shift_in_q  <= shift_in_d;
            bit_cnt_q  <= bit_cnt_d;
            half_cnt_q <= half_cnt_d;
            // Transfer completion handling
            if (end_of_byte) begin
                rfifo_push <= 1'b1; // store received byte
                // Block counter for SPIF
                if (blk_cnt_q == 3'd0) begin
                    // load new block size (ICNT + 1)
                    icnt_q   <= sper_q[7:6];
                    blk_cnt_q <= sper_q[7:6] + 3'd1; // ICNT+1
                    spif_q   <= 1'b1; // set interrupt flag
                end else begin
                    blk_cnt_q <= blk_cnt_q - 3'd1;
                end
            end
            // If SPE cleared, reset engine and flags
            if (!spcr_q[6]) begin
                cur_state   <= IDLE;
                sck_o       <= 1'b0;
                mosi_o      <= 1'b0;
                spif_q      <= 1'b0;
                blk_cnt_q   <= 3'd0;
                icnt_q      <= 2'd0;
                // Empty FIFOs (already cleared by reset or host)
                wfifo_cnt   <= 3'd0;
                wfifo_rd_ptr<= 2'd0;
                wfifo_wr_ptr<= 2'd0;
                rfifo_cnt   <= 3'd0;
                rfifo_rd_ptr<= 2'd0;
                rfifo_wr_ptr<= 2'd0;
                wcol_q      <= 1'b0;
            end
        end
    end

    // -----------------------------------------------------------------
    // Register sequential update (SPCR, SPER)
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q <= 8'h10; // reset value
            sper_q <= 8'h00;
        end else begin
            spcr_q <= spcr_d;
            sper_q <= sper_d;
        end
    end

    // -----------------------------------------------------------------
    // Read FIFO pop on host read of SPDR (ack_o && !we_i && adr_i==2)
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rfifo_pop <= 1'b0;
        end else begin
            if (ack_o && !we_i && (adr_i == 2'd2) && !rfifo_empty) begin
                rfifo_pop <= 1'b1;
            end else begin
                rfifo_pop <= 1'b0;
            end
        end
    end

    // -----------------------------------------------------------------
    // Interrupt output
    // -----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            inta_o <= 1'b0;
        else
            inta_o <= spif_q && spcr_q[7]; // SPIF && SPIE
    end

endmodule
