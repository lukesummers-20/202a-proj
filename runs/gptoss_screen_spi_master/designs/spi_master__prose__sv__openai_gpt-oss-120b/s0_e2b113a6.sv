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
    logic [7:0] spcr;       // control register
    logic [7:0] sper;       // extension register
    logic       spif;       // interrupt flag
    logic       wcol;       // write collision flag

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry, 8‑bit)
    // ------------------------------------------------------------
    // Write FIFO
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_head, wf_tail;
    logic [2:0] wf_cnt;                     // 0‑4
    // Read FIFO
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_head, rf_tail;
    logic [2:0] rf_cnt;                     // 0‑4

    // ------------------------------------------------------------
    // SPI shift registers and counters
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE = 2'b00,
        ST_RUN  = 2'b01,
        ST_DONE = 2'b10
    } state_t;
    state_t        state;

    logic [7:0]    tx_shift;
    logic [7:0]    rx_shift;
    logic [2:0]    bit_cnt;       // 0‑7
    logic [11:0]   half_period;   // half‑period in clk_i cycles
    logic [11:0]   half_cnt;      // countdown

    logic          sck_int;       // internal SCK before gating with SPE
    logic [1:0]    block_cnt;     // transfers done in current block

    // ------------------------------------------------------------
    // Output registers
    // ------------------------------------------------------------
    logic [7:0]    dat_o_reg;
    assign dat_o = dat_o_reg;

    // ------------------------------------------------------------
    // Continuous assignments
    // ------------------------------------------------------------
    assign ack_o = cyc_i && stb_i;
    assign inta_o = spcr[7] && spif;                // SPIE & SPIF
    assign sck_o = spcr[6] ? sck_int : 1'b0;        // SPE gated

    // ------------------------------------------------------------
    // Helper function: period from 4‑bit code
    // ------------------------------------------------------------
    function automatic logic [11:0] period_from_code(input logic [3:0] code);
        case (code)
            4'b0000: period_from_code = 12'd2;
            4'b0001: period_from_code = 12'd4;
            4'b0010: period_from_code = 12'd8;
            4'b0011: period_from_code = 12'd32;
            4'b0100: period_from_code = 12'd64;
            4'b0101: period_from_code = 12'd16;
            4'b0110: period_from_code = 12'd128;
            4'b0111: period_from_code = 12'd256;
            4'b1000: period_from_code = 12'd512;
            4'b1001: period_from_code = 12'd1024;
            4'b1010: period_from_code = 12'd2048;
            4'b1011: period_from_code = 12'd4096;
            default: period_from_code = 12'd2;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // ----- asynchronous reset (active low) -----
            spcr       <= 8'h10;    // bit4 forced 1, rest 0
            sper       <= 8'h00;
            spif       <= 1'b0;
            wcol       <= 1'b0;
            wf_head    <= 2'd0;
            wf_tail    <= 2'd0;
            wf_cnt     <= 3'd0;
            rf_head    <= 2'd0;
            rf_tail    <= 2'd0;
            rf_cnt     <= 3'd0;
            state      <= ST_IDLE;
            sck_int    <= 1'b0;
            mosi_o     <= 1'b0;
            dat_o_reg  <= 8'h00;
            tx_shift   <= 8'h00;
            rx_shift   <= 8'h00;
            bit_cnt    <= 3'd0;
            half_period<= 12'd2;
            half_cnt   <= 12'd0;
            block_cnt  <= 2'd0;
        end else begin
            // ------------------------------------------------
            // Bus handling (write side)
            // ------------------------------------------------
            if (cyc_i && stb_i && we_i) begin
                unique case (adr_i)
                    2'b00: begin                     // SPCR
                        spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    end
                    2'b01: begin                     // SPSR – only clear flags
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'b10: begin                     // SPDR – write data byte
                        if (spcr[6]) begin          // SPE must be 1
                            if (wf_cnt == 3'd4) begin
                                wcol <= 1'b1;       // write collision
                            end else begin
                                wf_mem[wf_tail] <= dat_i;
                                wf_tail <= wf_tail + 2'd1;
                                wf_cnt  <= wf_cnt + 3'd1;
                            end
                        end
                        // writes ignored when SPE = 0
                    end
                    2'b11: begin                     // SPER
                        sper <= dat_i;
                    end
                    default: ;
                endcase
            end

            // ------------------------------------------------
            // Bus handling (read side) – data is presented one cycle
            // ------------------------------------------------
            if (cyc_i && stb_i && !we_i) begin
                unique case (adr_i)
                    2'b00: dat_o_reg <= spcr;                     // SPCR (MSTR bit already 1)
                    2'b01: begin                                 // SPSR
                        dat_o_reg <= {
                            spif,                // bit7
                            wcol,                // bit6
                            2'b00,               // bits5‑4
                            (wf_cnt == 3'd4),    // WFFULL bit3
                            (wf_cnt == 3'd0),    // WFEMPTY bit2
                            (rf_cnt == 3'd4),    // RFFULL bit1
                            (rf_cnt == 3'd0)     // RFEMPTY bit0
                        };
                    end
                    2'b10: begin                                 // SPDR – read
                        if (rf_cnt != 3'd0) begin
                            dat_o_reg <= rf_mem[rf_head];
                            rf_head   <= rf_head + 2'd1;
                            rf_cnt    <= rf_cnt - 3'd1;
                        end else begin
                            dat_o_reg <= 8'h00; // host guarantees FIFO not empty
                        end
                    end
                    2'b11: dat_o_reg <= sper;                     // SPER
                    default: dat_o_reg <= 8'h00;
                endcase
            end

            // ------------------------------------------------
            // Core enable/disable handling
            // ------------------------------------------------
            if (!spcr[6]) begin                 // SPE = 0 → disabled core
                // clear volatile flags and FIFOs
                spif       <= 1'b0;
                wcol       <= 1'b0;
                wf_head    <= 2'd0;
                wf_tail    <= 2'd0;
                wf_cnt     <= 3'd0;
                rf_head    <= 2'd0;
                rf_tail    <= 2'd0;
                rf_cnt     <= 3'd0;
                block_cnt  <= 2'd0;
                state      <= ST_IDLE;
                sck_int    <= 1'b0;               // sck_o forced 0 when disabled
                mosi_o     <= 1'b0;
            end else begin
                // ------------------------------------------------
                // Transfer state machine
                // ------------------------------------------------
                case (state)
                    ST_IDLE: begin
                        // idle SCK level
                        sck_int <= spcr[3];          // CPOL
                        if (wf_cnt != 3'd0) begin
                            // start a new byte transfer
                            tx_shift   <= wf_mem[wf_head];
                            wf_head    <= wf_head + 2'd1;
                            wf_cnt     <= wf_cnt - 3'd1;
                            rx_shift   <= 8'h00;
                            bit_cnt    <= 3'd0;
                            // compute half‑period
                            logic [3:0] rate_code;
                            rate_code  = {sper[7:6], spcr[1:0]};
                            half_period<= period_from_code(rate_code) >> 1;
                            half_cnt   <= (period_from_code(rate_code) >> 1) - 1;
                            state      <= ST_RUN;
                        end
                    end
                    ST_RUN: begin
                        if (half_cnt != 0) begin
                            half_cnt <= half_cnt - 1;
                        end else begin
                            // toggle SCK
                            sck_int <= ~sck_int;
                            half_cnt <= half_period - 1;

                            // leading edge detection (sck != CPOL)
                            if (sck_int != spcr[3]) begin
                                // sample MISO
                                rx_shift <= {rx_shift[6:0], miso_i};
                                // CPHA = 1 -> MOSI changes on leading edge
                                if (spcr[2]) begin
                                    mosi_o <= tx_shift[7-bit_cnt];
                                end
                            end else begin
                                // trailing edge (back to CPOL)
                                // CPHA = 0 -> MOSI changes on trailing edge
                                if (!spcr[2]) begin
                                    mosi_o <= tx_shift[7-bit_cnt];
                                end
                                // advance bit counter after trailing edge
                                if (bit_cnt == 3'd7) begin
                                    state <= ST_DONE;
                                end else begin
                                    bit_cnt <= bit_cnt + 1;
                                end
                            end
                        end
                    end
                    ST_DONE: begin
                        // store received byte into read FIFO
                        if (rf_cnt != 3'd4) begin
                            rf_mem[rf_tail] <= rx_shift;
                            rf_tail <= rf_tail + 2'd1;
                            rf_cnt  <= rf_cnt + 3'd1;
                        end
                        // update block counter and SPIF
                        if (block_cnt == sper[7:6]) begin
                            spif      <= 1'b1;
                            block_cnt <= 2'd0;
                        end else begin
                            block_cnt <= block_cnt + 2'd1;
                        end
                        // back to idle; SCK rests at CPOL
                        sck_int <= spcr[3];
                        state   <= ST_IDLE;
                    end
                    default: state <= ST_IDLE;
                endcase
            end
        end
    end
endmodule
