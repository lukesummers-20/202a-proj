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
    // ------------------------------------------------------------
    // Register definitions
    // ------------------------------------------------------------
    // SPCR – Control Register (reset 0x10)
    logic [7:0] spcr_q;
    // SPER – Extension Register (reset 0x00)
    logic [7:0] sper_q;
    // SPSR – Status Register (flags)
    logic        spif_q;   // bit7
    logic        wcol_q;   // bit6

    // ------------------------------------------------------------
    // FIFO definitions (depth = 4)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W  = 2; // 2 bits for 0..3

    // Write FIFO (bytes to transmit)
    logic [7:0] wfifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] wfifo_wr_ptr, wfifo_rd_ptr;
    logic [FIFO_PTR_W  :0] wfifo_cnt; // 0..4

    // Read FIFO (bytes received)
    logic [7:0] rfifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] rfifo_wr_ptr, rfifo_rd_ptr;
    logic [FIFO_PTR_W  :0] rfifo_cnt; // 0..4

    // ------------------------------------------------------------
    // Bus request / acknowledge handling
    // ------------------------------------------------------------
    logic request_d;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            request_d <= 1'b0;
            ack_o     <= 1'b0;
        end else begin
            // latch a request
            if (cyc_i && stb_i && !request_d)
                request_d <= 1'b1;
            // clear request after ack
            if (ack_o)
                request_d <= 1'b0;

            ack_o <= request_d; // one‑cycle pulse
        end
    end

    // ------------------------------------------------------------
    // Register read data multiplexing
    // ------------------------------------------------------------
    logic [7:0] read_data_mux;
    always_comb begin
        case (adr_i)
            2'd0: read_data_mux = {spcr_q[7:5], 1'b1, spcr_q[3:0]}; // bit4 forced to 1
            2'd1: read_data_mux = {spif_q, wcol_q, 2'b00,
                                   (wfifo_cnt == FIFO_DEPTH), (wfifo_cnt == 0),
                                   (rfifo_cnt == FIFO_DEPTH), (rfifo_cnt == 0)};
            2'd2: read_data_mux = (rfifo_cnt != 0) ? rfifo_mem[rfifo_rd_ptr] : 8'h00;
            2'd3: read_data_mux = sper_q;
            default: read_data_mux = 8'h00;
        endcase
    end
    assign dat_o = read_data_mux;

    // ------------------------------------------------------------
    // Register write handling
    // ------------------------------------------------------------
    // helper signals
    logic we_spcr, we_sper, we_spsr, we_spdr;
    assign we_spcr = (adr_i == 2'd0) && we_i;
    assign we_sper = (adr_i == 2'd3) && we_i;
    assign we_spsr = (adr_i == 2'd1) && we_i;
    assign we_spdr = (adr_i == 2'd2) && we_i;

    // SPCR write (bit4 is read‑only 1, store but mask on read)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            spcr_q <= 8'h10;
        else if (we_spcr)
            spcr_q <= dat_i;
    end

    // SPER write
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            sper_q <= 8'h00;
        else if (we_sper)
            sper_q <= dat_i;
    end

    // SPSR write – only clear bits 7 and 6 when written 1
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif_q <= 1'b0;
            wcol_q <= 1'b0;
        end else if (we_spsr) begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
        end
    end

    // Write FIFO push (SPDR)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wfifo_wr_ptr <= 0;
            wfifo_rd_ptr <= 0;
            wfifo_cnt    <= 0;
        end else begin
            if (we_spdr) begin
                if (wfifo_cnt == FIFO_DEPTH) begin
                    wcol_q <= 1'b1; // set write collision
                end else begin
                    wfifo_mem[wfifo_wr_ptr] <= dat_i;
                    wfifo_wr_ptr <= wfifo_wr_ptr + 1'b1;
                    wfifo_cnt    <= wfifo_cnt + 1'b1;
                end
            end
        end
    end

    // Read FIFO pop (SPDR read)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rfifo_wr_ptr <= 0;
            rfifo_rd_ptr <= 0;
            rfifo_cnt    <= 0;
        end else begin
            if (ack_o && !we_i && adr_i == 2'd2 && rfifo_cnt != 0) begin
                // pop on read
                rfifo_rd_ptr <= rfifo_rd_ptr + 1'b1;
                rfifo_cnt    <= rfifo_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // SPI core – clock divider
    // ------------------------------------------------------------
    function automatic int period_from_code(input logic [3:0] code);
        // returns full period in clk cycles
        case (code)
            4'd0: period_from_code = 2;
            4'd1: period_from_code = 4;
            4'd2: period_from_code = 8;
            4'd3: period_from_code = 32;
            4'd4: period_from_code = 64;
            4'd5: period_from_code = 16;
            4'd6: period_from_code = 128;
            4'd7: period_from_code = 256;
            4'd8: period_from_code = 512;
            4'd9: period_from_code = 1024;
            4'd10: period_from_code = 2048;
            4'd11: period_from_code = 4096;
            default: period_from_code = 2; // unused codes never appear
        endcase
    endfunction

    // Combine rate code bits
    logic [3:0] rate_code;
    assign rate_code = {sper_q[1:0], spcr_q[1:0]}; // ESPR (bits1:0) as upper bits

    // Derived timing parameters
    int full_period;
    int half_period;
    always_comb begin
        full_period = period_from_code(rate_code);
        half_period = full_period >> 1;
    end

    // ------------------------------------------------------------
    // Transfer state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE,
        S_BIT
    } state_t;
    state_t cur_state, nxt_state;

    // counters and shift registers
    logic [$clog2(8):0] bit_cnt; // counts 0..8
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;
    logic [15:0] sck_cnt; // counts down half‑period
    logic sck_edge;       // 1 when sck toggles this cycle
    logic sck_lead;       // 1 when edge is leading (away from CPOL)
    logic sck_trail;      // 1 when edge is trailing (toward CPOL)

    // Control signals
    logic spe;            // enable bit from SPCR[6]
    logic cpol;           // CPOL from SPCR[3]
    logic cpha;           // CPHA from SPCR[2]
    logic [1:0] icnt;     // ICNT from SPER[7:6]
    assign spe   = spcr_q[6];
    assign cpol  = spcr_q[3];
    assign cpha  = spcr_q[2];
    assign icnt  = sper_q[7:6];

    // SPIF block counter
    logic [$clog2(4):0] block_cnt; // upto 4 transfers
    logic block_full; // when block_cnt == icnt+1

    // FSM sequential
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            cur_state   <= S_IDLE;
            sck_o       <= 1'b0;
            sck_cnt     <= 0;
            sck_edge    <= 1'b0;
            sck_lead   <= 1'b0;
            sck_trail  <= 1'b0;
            bit_cnt     <= 0;
            tx_shift    <= 8'h00;
            rx_shift    <= 8'h00;
            block_cnt   <= 0;
            spif_q      <= 1'b0;
        end else begin
            cur_state <= nxt_state;

            // default edge signals
            sck_edge  <= 1'b0;
            sck_lead  <= 1'b0;
            sck_trail <= 1'b0;

            // --------------------------------------------------------
            // Clock divider – only active when a transfer is ongoing
            // --------------------------------------------------------
            if (cur_state != S_IDLE) begin
                if (sck_cnt == 0) begin
                    // toggle sck_o
                    sck_o    <= ~sck_o;
                    sck_cnt  <= half_period - 1;
                    sck_edge <= 1'b1;
                    // detect leading / trailing relative to CPOL
                    if (sck_o != cpol) begin
                        sck_lead <= 1'b1;
                    end else begin
                        sck_trail <= 1'b1;
                    end
                end else begin
                    sck_cnt <= sck_cnt - 1'b1;
                end
            end else begin
                // idle – enforce idle level
                sck_o   <= cpol;
                sck_cnt <= half_period - 1;
            end

            // --------------------------------------------------------
            // Transfer handling
            // --------------------------------------------------------
            case (cur_state)
                S_IDLE: begin
                    if (spe && wfifo_cnt != 0) begin
                        // start new byte transfer
                        tx_shift        <= wfifo_mem[wfifo_rd_ptr];
                        wfifo_rd_ptr    <= wfifo_rd_ptr + 1'b1;
                        wfifo_cnt       <= wfifo_cnt - 1'b1;
                        bit_cnt         <= 0;
                        rx_shift        <= 8'h00;
                        // first MOSI value (CPHA = 0 case)
                        if (!cpha) mosi_o <= wfifo_mem[wfifo_rd_ptr][7];
                        else      mosi_o <= 1'b0; // will be set on leading edge
                    end
                end
                S_BIT: begin
                    // Edge driven actions
                    if (sck_edge) begin
                        // Leading edge actions
                        if (sck_lead) begin
                            // Sample MISO on leading edge when CPHA=0
                            if (!cpha) begin
                                rx_shift <= {rx_shift[6:0], miso_i};
                            end else begin
                                // CPHA =1 : shift tx and present next bit
                                tx_shift <= {tx_shift[6:0], 1'b0};
                                mosi_o   <= tx_shift[6];
                            end
                        end
                        // Trailing edge actions
                        if (sck_trail) begin
                            // Sample MISO on trailing edge when CPHA=1
                            if (cpha) begin
                                rx_shift <= {rx_shift[6:0], miso_i};
                            end
                            // For CPHA=0 shift tx and update MOSI after trailing edge
                            if (!cpha) begin
                                tx_shift <= {tx_shift[6:0], 1'b0};
                                mosi_o   <= tx_shift[6];
                            end
                            // Increment bit count after a full bit period
                            bit_cnt <= bit_cnt + 1'b1;
                        end
                    end

                    // Transfer complete?
                    if (bit_cnt == 8) begin
                        // push received byte into read FIFO
                        if (rfifo_cnt != FIFO_DEPTH) begin
                            rfifo_mem[rfifo_wr_ptr] <= rx_shift;
                            rfifo_wr_ptr <= rfifo_wr_ptr + 1'b1;
                            rfifo_cnt    <= rfifo_cnt + 1'b1;
                        end
                        // Update block counter for SPIF
                        block_cnt <= block_cnt + 1'b1;
                        if (block_cnt == (icnt + 1'b1)) begin
                            spif_q   <= 1'b1;
                            block_cnt <= 0;
                        end
                        // Determine next action
                        if (spe && wfifo_cnt != 0) begin
                            // immediately start next byte
                            tx_shift        <= wfifo_mem[wfifo_rd_ptr];
                            wfifo_rd_ptr    <= wfifo_rd_ptr + 1'b1;
                            wfifo_cnt       <= wfifo_cnt - 1'b1;
                            bit_cnt         <= 0;
                            rx_shift        <= 8'h00;
                            // first MOSI for the new byte
                            if (!cpha) mosi_o <= wfifo_mem[wfifo_rd_ptr][7];
                            else      mosi_o <= 1'b0;
                        end else begin
                            // go idle
                            // sck_o will be forced to CPOL by idle logic
                        end
                    end
                end
                default: ;
            endcase
        end
    end

    // Next state logic
    always_comb begin
        nxt_state = cur_state;
        case (cur_state)
            S_IDLE: begin
                if (spe && wfifo_cnt != 0)
                    nxt_state = S_BIT;
            end
            S_BIT: begin
                if (bit_cnt == 8) begin
                    // stay in S_BIT if another transfer starts, otherwise idle
                    if (spe && wfifo_cnt != 0)
                        nxt_state = S_BIT; // continue with next byte
                    else
                        nxt_state = S_IDLE;
                end
            end
            default: nxt_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Interrupt output
    // ------------------------------------------------------------
    assign inta_o = spif_q && spcr_q[7]; // SPIE = bit7

    // ------------------------------------------------------------
    // Reset handling for FIFOs & flags when SPE cleared
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // already handled in the big reset above
        end else begin
            if (!spe) begin
                // clear FIFOs
                wfifo_wr_ptr <= 0;
                wfifo_rd_ptr <= 0;
                wfifo_cnt    <= 0;
                rfifo_wr_ptr <= 0;
                rfifo_rd_ptr <= 0;
                rfifo_cnt    <= 0;
                // clear flags
                spif_q      <= 1'b0;
                wcol_q      <= 1'b0;
                block_cnt   <= 0;
                // abort any ongoing transfer
                cur_state   <= S_IDLE;
                sck_o       <= cpol;
            end
        end
    end

endmodule
