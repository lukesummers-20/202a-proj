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
    // SPCR
    logic [7:0] spcr_reg;
    // SPER
    logic [7:0] sper_reg;
    // Status flags
    logic       spif;   // SPI interrupt flag
    logic       wcol;   // Write collision flag

    // ------------------------------------------------------------
    // Decode register fields
    // ------------------------------------------------------------
    logic       spie; assign spie = spcr_reg[7];
    logic       spe; assign spe = spcr_reg[6];
    // spcr_reg[5] is reserved, stored but not used
    // spcr_reg[4] reads as 1 regardless of write
    logic       cpol; assign cpol = spcr_reg[3];
    logic       cpha; assign cpha = spcr_reg[2];
    logic [1:0] spr; assign spr = spcr_reg[1:0];   // lower rate bits

    logic [1:0] icnt; assign icnt = sper_reg[7:6];   // interrupt count
    // sper_reg[5:2] reserved, stored but not used
    logic [1:0] esp; assign esp = sper_reg[1:0];   // upper rate bits

    // ------------------------------------------------------------
    // Rate code to half‑period conversion (in clk_i cycles)
    // ------------------------------------------------------------
    function automatic int get_half_period (logic [3:0] code);
        // code = {esp, spr}
        case (code)
            4'b0000: get_half_period = 1;   // 2 cycles full period
            4'b0001: get_half_period = 2;   // 4
            4'b0010: get_half_period = 4;   // 8
            4'b0011: get_half_period = 16; // 32
            4'b0100: get_half_period = 32; // 64
            4'b0101: get_half_period = 8;  // 16
            4'b0110: get_half_period = 64; // 128
            4'b0111: get_half_period = 128;// 256
            4'b1000: get_half_period = 256;// 512
            4'b1001: get_half_period = 512;// 1024
            4'b1010: get_half_period = 1024;// 2048
            4'b1011: get_half_period = 2048;// 4096
            default: get_half_period = 1;   // unused codes, default to minimum
        endcase
    endfunction

    // ------------------------------------------------------------
    // FIFO implementation (4‑deep)
    // ------------------------------------------------------------
    typedef struct packed {
        logic [7:0]  data;
    } fifo_entry_t;

    // Write FIFO
    fifo_entry_t wfifo_mem [0:3];
    logic [$clog2(4)-1:0] wfifo_head; // points to next byte to read (oldest)
    logic [$clog2(4)-1:0] wfifo_tail; // points to next free slot
    logic [2:0]          wfifo_cnt;  // 0‑4

    // Read FIFO
    fifo_entry_t rfifo_mem [0:3];
    logic [$clog2(4)-1:0] rfifo_head;
    logic [$clog2(4)-1:0] rfifo_tail;
    logic [2:0]          rfifo_cnt;

    // ------------------------------------------------------------
    // SPI transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE   = 2'd0,
        ST_LOAD   = 2'd1,
        ST_BIT    = 2'd2
    } state_t;

    state_t                 cur_state, nxt_state;
    logic [7:0]             tx_shift, rx_shift;
    logic [2:0]             bit_cnt;          // 0‑7
    int                     half_period;      // from rate code
    int                     period_cnt;       // counts clk cycles up to half_period
    logic                   sck_int;          // internal sck value
    logic                   mosi_int;         // internal mosi
    logic                   edge_tick;        // indicates a half‑period edge
    logic                   leading_edge;     // true when sck after toggle != CPOL

    // ------------------------------------------------------------
    // Transfer block counter for SPIF
    // ------------------------------------------------------------
    logic [2:0] blk_cnt; // counts remaining transfers in current block (max 4)

    // ------------------------------------------------------------
    // Bus acknowledge generation (single‑cycle pulse)
    // ------------------------------------------------------------
    logic ack_d;
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            ack_d <= 1'b0;
        end else begin
            ack_o <= cyc_i && stb_i && !ack_d;
            ack_d <= cyc_i && stb_i;
        end
    end

    // ------------------------------------------------------------
    // Register write handling
    // ------------------------------------------------------------
    // SPCR write
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= 8'h10; // reset value 0x10
        end else if (cyc_i && stb_i && we_i && (adr_i == 2'd0)) begin
            spcr_reg <= dat_i;
        end
    end

    // SPER write
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            sper_reg <= 8'h00;
        end else if (cyc_i && stb_i && we_i && (adr_i == 2'd3)) begin
            sper_reg <= dat_i;
        end
    end

    // SPSR write - clear flags
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif <= 1'b0;
            wcol <= 1'b0;
        end else if (cyc_i && stb_i && we_i && (adr_i == 2'd1)) begin
            if (dat_i[7]) spif <= 1'b0; // clear SPIF
            if (dat_i[6]) wcol <= 1'b0; // clear WCOL
        end
    end

    // ------------------------------------------------------------
    // Write FIFO handling (SPDR write)
    // ------------------------------------------------------------
    logic write_fifo_push;
    assign write_fifo_push = cyc_i && stb_i && we_i && (adr_i == 2'd2) && spe;

    // Push logic
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wfifo_head <= '0;
            wfifo_tail <= '0;
            wfifo_cnt  <= 3'd0;
            wcol       <= 1'b0;
        end else if (!spe) begin
            // core disabled – clear FIFO
            wfifo_head <= '0;
            wfifo_tail <= '0;
            wfifo_cnt  <= 3'd0;
            wcol       <= 1'b0;
        end else if (write_fifo_push) begin
            if (wfifo_cnt == 3'd4) begin
                // FIFO full – set collision flag, contents become undefined
                wcol <= 1'b1;
                // FIFO contents unspecified – we simply do not change them
            end else begin
                wfifo_mem[wfifo_tail].data <= dat_i;
                wfifo_tail <= wfifo_tail + 1'b1;
                wfifo_cnt  <= wfifo_cnt + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Read FIFO handling (SPDR read)
    // ------------------------------------------------------------
    logic read_fifo_pop;
    assign read_fifo_pop = cyc_i && stb_i && !we_i && (adr_i == 2'd2);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rfifo_head <= '0;
            rfifo_tail <= '0;
            rfifo_cnt  <= 3'd0;
        end else if (!spe) begin
            // core disabled – clear read FIFO
            rfifo_head <= '0;
            rfifo_tail <= '0;
            rfifo_cnt  <= 3'd0;
        end else if (read_fifo_pop) begin
            if (rfifo_cnt != 3'd0) begin
                rfifo_head <= rfifo_head + 1'b1;
                rfifo_cnt  <= rfifo_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Transfer block counter (SPIF)
    // ------------------------------------------------------------
    // Reset/reload when core enabled
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            blk_cnt <= 3'd0;
            spif    <= 1'b0;
        end else if (!spe) begin
            blk_cnt <= 3'd0;
            spif    <= 1'b0;
        end else if (cur_state == ST_BIT && edge_tick && !leading_edge && (bit_cnt == 3'd7)) begin
            // A transfer just finished (after last trailing edge)
            if (blk_cnt == 3'd0) begin
                spif    <= 1'b1; // set interrupt flag
                blk_cnt <= icnt + 1'b1; // reload for next block
            end else begin
                blk_cnt <= blk_cnt - 1'b1;
            end
        end else if (cur_state == ST_IDLE && spe && blk_cnt == 3'd0) begin
            // first block after enable
            blk_cnt <= icnt + 1'b1;
        end
    end

    // ------------------------------------------------------------
    // SPI state machine
    // ------------------------------------------------------------
    // Compute half period from current rate code
    always_comb begin
        half_period = get_half_period({esp, spr});
    end

    // Edge tick generation
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            period_cnt <= 0;
            edge_tick  <= 1'b0;
        end else if (!spe) begin
            period_cnt <= 0;
            edge_tick  <= 1'b0;
        end else if (cur_state == ST_BIT) begin
            if (period_cnt == half_period - 1) begin
                period_cnt <= 0;
                edge_tick  <= 1'b1;
            end else begin
                period_cnt <= period_cnt + 1;
                edge_tick  <= 1'b0;
            end
        end else begin
            period_cnt <= 0;
            edge_tick  <= 1'b0;
        end
    end

    // Determine leading vs trailing edge after toggle
    always_comb begin
        leading_edge = (sck_int != cpol);
    end

    // State transition logic
    always_comb begin
        nxt_state = cur_state;
        case (cur_state)
            ST_IDLE: begin
                if (spe && (wfifo_cnt != 3'd0)) begin
                    nxt_state = ST_LOAD;
                end
            end
            ST_LOAD: begin
                // After loading, immediately go to bit processing
                nxt_state = ST_BIT;
            end
            ST_BIT: begin
                if (edge_tick && !leading_edge && (bit_cnt == 3'd7)) begin
                    // Last trailing edge of a byte -> transfer ends
                    nxt_state = ST_IDLE;
                end
            end
            default: nxt_state = ST_IDLE;
        endcase
        // Abort any transfer if core disabled
        if (!spe) nxt_state = ST_IDLE;
    end

    // Sequential state register
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) cur_state <= ST_IDLE;
        else cur_state <= nxt_state;
    end

    // Core operation
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // reset all internal registers
            tx_shift   <= 8'h00;
            rx_shift   <= 8'h00;
            bit_cnt    <= 3'd0;
            sck_int    <= 1'b0;
            mosi_int   <= 1'b0;
            // FIFO pointers already reset elsewhere
        end else begin
            // Default assignments
            // sck_int holds previous value unless we toggle
            // mosi_int holds previous unless we change

            // SCK handling
            if (cur_state == ST_BIT && edge_tick) begin
                sck_int <= ~sck_int; // toggle
            end else if (!spe) begin
                sck_int <= cpol; // force idle level
            end

            // State‑specific actions
            case (cur_state)
                ST_IDLE: begin
                    // nothing
                end
                ST_LOAD: begin
                    // Pop from write FIFO
                    tx_shift <= wfifo_mem[wfifo_head].data;
                    wfifo_head <= wfifo_head + 1'b1;
                    wfifo_cnt  <= wfifo_cnt - 1'b1;
                    // Prepare MOSI for CPHA=0 (output before first leading edge)
                    if (!cpha) mosi_int <= wfifo_mem[wfifo_head].data[7];
                    bit_cnt  <= 3'd0;
                end
                ST_BIT: begin
                    if (edge_tick) begin
                        if (leading_edge) begin
                            // Leading edge actions
                            if (cpha) begin
                                // Output next bit at leading edge for CPHA=1
                                mosi_int <= tx_shift[7];
                            end
                        end else begin
                            // Trailing edge actions
                            // Sample MISO
                            rx_shift <= {rx_shift[6:0], miso_i};
                            // Shift transmit register left
                            tx_shift <= {tx_shift[6:0], 1'b0};

                            // For CPHA=0 output next bit after capture
                            if (!cpha) begin
                                mosi_int <= tx_shift[7];
                            end

                            // Increment bit count
                            bit_cnt <= bit_cnt + 1'b1;

                            // If this was the last bit, push received byte to read FIFO
                            if (bit_cnt == 3'd7) begin
                                if (rfifo_cnt != 3'd4) begin
                                    rfifo_mem[rfifo_tail].data <= {rx_shift[6:0], miso_i};
                                    rfifo_tail <= rfifo_tail + 1'b1;
                                    rfifo_cnt  <= rfifo_cnt + 1'b1;
                                end
                                // rx_shift already holds full byte (including current miso_i)
                            end
                        end
                    end
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Generate outputs
    // ------------------------------------------------------------
    // Data output (read side)
    always_comb begin
        dat_o = 8'h00;
        case (adr_i)
            2'd0: begin // SPCR
                dat_o = spcr_reg;
                dat_o[4] = 1'b1; // MSTR always reads 1
            end
            2'd1: begin // SPSR
                dat_o[7] = spif;
                dat_o[6] = wcol;
                dat_o[5] = 1'b0;
                dat_o[4] = 1'b0;
                dat_o[3] = (wfifo_cnt == 3'd4); // WFFULL
                dat_o[2] = (wfifo_cnt == 3'd0); // WFEMPTY
                dat_o[1] = (rfifo_cnt == 3'd4); // RFFULL
                dat_o[0] = (rfifo_cnt == 3'd0); // RFEMPTY
            end
            2'd2: begin // SPDR
                // Return oldest byte from read FIFO (valid when read)
                if (rfifo_cnt != 3'd0) begin
                    dat_o = rfifo_mem[rfifo_head].data;
                end else begin
                    dat_o = 8'h00;
                end
            end
            2'd3: begin // SPER
                dat_o = sper_reg;
            end
            default: dat_o = 8'h00;
        endcase
    end

    // sck_o and mosi_o driving
    assign sck_o   = sck_int;
    assign mosi_o  = mosi_int;

    // Interrupt output (one‑cycle allowed delay)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else inta_o <= spif && spie;
    end

endmodule
