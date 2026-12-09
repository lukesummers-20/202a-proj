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
    logic [7:0] spor_reg;

    // Status bits
    logic       spif;   // interrupt flag
    logic       wcol;   // write collision flag

    // ------------------------------------------------------------
    // FIFO definitions (4‑entry each)
    // ------------------------------------------------------------
    // Write FIFO
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_wr_ptr, wf_rd_ptr;
    logic [2:0] wf_cnt;               // 0–4
    // Read FIFO
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_wr_ptr, rf_rd_ptr;
    logic [2:0] rf_cnt;               // 0–4

    // ------------------------------------------------------------
    // Bus acknowledge generation (single‑cycle pulse)
    // ------------------------------------------------------------
    logic access;
    assign access = cyc_i && stb_i;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= access && !ack_o; // pulse on first cycle of a new access
        end
    end

    // ------------------------------------------------------------
    // Register read data (combinational)
    // ------------------------------------------------------------
    logic [7:0] rd_data;
    always_comb begin
        case (adr_i)
            2'd0: rd_data = spcr_reg | 8'h10; // force MSTR bit (4) to 1
            2'd1: begin
                rd_data = {
                    spif,                // bit7
                    wcol,                // bit6
                    2'b00,               // bits5-4
                    (wf_cnt == 4),      // WFFULL bit3
                    (wf_cnt == 0),      // WFEMPTY bit2
                    (rf_cnt == 4),      // RFFULL bit1
                    (rf_cnt == 0)       // RFEMPTY bit0
                };
            end
            2'd2: rd_data = (rf_cnt != 0) ? rf_mem[rf_rd_ptr] : 8'h00;
            2'd3: rd_data = spor_reg;
            default: rd_data = 8'h00;
        endcase
    end

    // dat_o driven only during a read access
    always_comb begin
        dat_o = (we_i == 1'b0 && access) ? rd_data : 8'h00;
    end

    // ------------------------------------------------------------
    // Write handling (registers & FIFOs)
    // ------------------------------------------------------------
    // SPCR write
    logic spe;     // core enable
    logic cpol;    // clock polarity
    logic cpha;    // clock phase
    logic [1:0] spr; // lower rate bits
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_reg <= 8'h10; // reset value
        end else if (we_i && (adr_i == 2'd0) && access) begin
            spcr_reg <= {
                dat_i[7],                // SPIE
                dat_i[6],                // SPE
                dat_i[5],                // reserved
                1'b1,                    // MSTR forced to 1 on read
                dat_i[3],                // CPOL
                dat_i[2],                // CPHA
                dat_i[1:0]               // SPR
            };
        end
    end
    assign spe   = spcr_reg[6];
    assign cpol  = spcr_reg[3];
    assign cpha  = spcr_reg[2];
    assign spr   = spcr_reg[1:0];

    // SPER write
    logic [1:0] icnt; // block size -1
    logic [1:0] espr; // upper rate bits
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spor_reg <= 8'h00;
        end else if (we_i && (adr_i == 2'd3) && access) begin
            spor_reg <= dat_i;
        end
    end
    assign icnt = spor_reg[7:6];
    assign espr = spor_reg[1:0];

    // SPSR write (clears flags)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif <= 1'b0;
            wcol <= 1'b0;
        end else if (we_i && (adr_i == 2'd1) && access) begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
        end
    end

    // SPDR write → write FIFO
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wf_wr_ptr <= 2'd0;
            wf_rd_ptr <= 2'd0;
            wf_cnt    <= 3'd0;
            wcol      <= 1'b0;
        end else if (we_i && (adr_i == 2'd2) && access) begin
            if (spe) begin
                if (wf_cnt == 3'd4) begin
                    wcol <= 1'b1; // collision
                end else begin
                    wf_mem[wf_wr_ptr] <= dat_i;
                    wf_wr_ptr <= wf_wr_ptr + 2'd1;
                    wf_cnt    <= wf_cnt + 3'd1;
                end
            end
        end
    end

    // SPDR read → read FIFO pop
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rf_wr_ptr <= 2'd0;
            rf_rd_ptr <= 2'd0;
            rf_cnt    <= 3'd0;
        end else if (!we_i && (adr_i == 2'd2) && access) begin
            if (rf_cnt != 0) begin
                rf_rd_ptr <= rf_rd_ptr + 2'd1;
                rf_cnt    <= rf_cnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // Rate code → period (clk cycles) lookup
    // ------------------------------------------------------------
    function automatic int period_from_code(input [3:0] code);
        case (code)
            4'd0 : period_from_code = 2;
            4'd1 : period_from_code = 4;
            4'd2 : period_from_code = 8;
            4'd3 : period_from_code = 32;
            4'd4 : period_from_code = 64;
            4'd5 : period_from_code = 16;
            4'd6 : period_from_code = 128;
            4'd7 : period_from_code = 256;
            4'd8 : period_from_code = 512;
            4'd9 : period_from_code = 1024;
            4'd10: period_from_code = 2048;
            4'd11: period_from_code = 4096;
            default: period_from_code = 2;
        endcase
    endfunction

    logic [3:0] rate_code;
    assign rate_code = {espr, spr};

    int period;
    int half_period;
    always_comb begin
        period      = period_from_code(rate_code);
        half_period = period >> 1;
    end

    // ------------------------------------------------------------
    // Transfer state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE,
        ST_LOAD,
        ST_ACTIVE
    } xfer_state_t;

    xfer_state_t   xfer_state, xfer_state_nxt;
    logic [11:0]   clk_div_cnt, clk_div_cnt_nxt; // enough for 4096
    logic          sck_int, sck_int_nxt;
    logic          edge_pulse, edge_is_leading;
    logic [7:0]    shift_out, shift_out_nxt;
    logic [7:0]    shift_in,  shift_in_nxt;
    logic [2:0]    bit_cnt, bit_cnt_nxt;
    logic [1:0]    block_cnt, block_cnt_nxt;
    logic          spif_nxt;
    logic          wcol_nxt;

    // default combinatorial assignments
    always_comb begin
        // defaults
        xfer_state_nxt   = xfer_state;
        clk_div_cnt_nxt  = clk_div_cnt;
        sck_int_nxt      = sck_int;
        edge_pulse       = 1'b0;
        edge_is_leading  = 1'b0;
        shift_out_nxt    = shift_out;
        shift_in_nxt     = shift_in;
        bit_cnt_nxt      = bit_cnt;
        block_cnt_nxt    = block_cnt;
        spif_nxt         = spif;
        wcol_nxt         = wcol;

        case (xfer_state)
            ST_IDLE: begin
                // idle SCK level depends on SPE
                sck_int_nxt = (spe) ? cpol : 1'b0;
                // if enabled and write FIFO non‑empty, start a transfer
                if (spe && (wf_cnt != 0)) begin
                    // load first byte
                    shift_out_nxt = wf_mem[wf_rd_ptr];
                    // prepare counters
                    clk_div_cnt_nxt = half_period - 1;
                    bit_cnt_nxt    = 3'd7;
                    // FIFO pop
                    // (pop will be applied in sequential block below)
                    xfer_state_nxt = ST_ACTIVE;
                    // for CPHA=0, MOSI must be valid before first leading edge
                    if (!cpha) mosi_o = wf_mem[wf_rd_ptr][7];
                end
            end
            ST_ACTIVE: begin
                // generate SCK toggling
                if (clk_div_cnt == 0) begin
                    sck_int_nxt = ~sck_int;
                    clk_div_cnt_nxt = half_period - 1;
                    edge_pulse = 1'b1;
                    edge_is_leading = (sck_int_nxt != cpol);
                end else begin
                    clk_div_cnt_nxt = clk_div_cnt - 1;
                end

                // Handle bit shifting on edges
                if (edge_pulse) begin
                    if (edge_is_leading) begin
                        // Leading edge actions
                        if (cpha) begin
                            // output MOSI
                            mosi_o = shift_out[7];
                            shift_out_nxt = {shift_out[6:0],1'b0};
                        end else begin
                            // sample MISO
                            shift_in_nxt = {shift_in[6:0], miso_i};
                        end
                    end else begin
                        // Trailing edge actions
                        if (cpha) begin
                            // sample MISO
                            shift_in_nxt = {shift_in[6:0], miso_i};
                        end else begin
                            // output MOSI
                            mosi_o = shift_out[7];
                            shift_out_nxt = {shift_out[6:0],1'b0};
                        end
                        // bit count management
                        if (bit_cnt == 0) begin
                            // byte complete → push to read FIFO
                            if (rf_cnt != 4) begin
                                rf_mem[rf_wr_ptr] = shift_in_nxt;
                                // rf_wr_ptr and rf_cnt will be updated sequentially
                            end
                            // update block counter & SPIF
                            if (block_cnt == icnt) begin
                                spif_nxt = 1'b1;
                                block_cnt_nxt = 2'd0;
                            end else begin
                                block_cnt_nxt = block_cnt + 2'd1;
                            end
                            // decide next byte or idle
                            if (wf_cnt != 0) begin
                                // load next byte (will happen next cycle in ST_LOAD)
                                xfer_state_nxt = ST_LOAD;
                            end else begin
                                // no more data, go idle
                                xfer_state_nxt = ST_IDLE;
                            end
                        end else begin
                            bit_cnt_nxt = bit_cnt - 1;
                        end
                    end
                end
            end
            ST_LOAD: begin
                // load next byte from write FIFO (pop)
                shift_out_nxt = wf_mem[wf_rd_ptr];
                // reset counters for next byte
                clk_div_cnt_nxt = half_period - 1;
                bit_cnt_nxt = 3'd7;
                // for CPHA=0, MOSI must be set now
                if (!cpha) mosi_o = wf_mem[wf_rd_ptr][7];
                xfer_state_nxt = ST_ACTIVE;
            end
        endcase
    end

    // Sequential block updating state and FIFOs
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            xfer_state    <= ST_IDLE;
            clk_div_cnt   <= 0;
            sck_int       <= 1'b0;
            shift_out     <= 8'd0;
            shift_in      <= 8'd0;
            bit_cnt       <= 3'd0;
            block_cnt     <= 2'd0;
            spif          <= 1'b0;
            wcol          <= 1'b0;
            // FIFO pointers reset
            wf_rd_ptr <= 2'd0;
            wf_wr_ptr <= 2'd0;
            wf_cnt    <= 3'd0;
            rf_wr_ptr <= 2'd0;
            rf_rd_ptr <= 2'd0;
            rf_cnt    <= 3'd0;
        end else begin
            // state machine registers
            xfer_state   <= xfer_state_nxt;
            clk_div_cnt  <= clk_div_cnt_nxt;
            sck_int      <= sck_int_nxt;
            shift_out    <= shift_out_nxt;
            shift_in     <= shift_in_nxt;
            bit_cnt      <= bit_cnt_nxt;
            block_cnt    <= block_cnt_nxt;
            spif         <= spif_nxt;
            wcol         <= wcol_nxt;

            // FIFO pops for a new transfer
            if ((xfer_state == ST_IDLE) && spe && (wf_cnt != 0)) begin
                wf_rd_ptr <= wf_rd_ptr + 2'd1;
                wf_cnt    <= wf_cnt - 3'd1;
            end

            // FIFO pop for load state (next byte)
            if (xfer_state == ST_LOAD) begin
                wf_rd_ptr <= wf_rd_ptr + 2'd1;
                wf_cnt    <= wf_cnt - 3'd1;
            end

            // Push received byte into read FIFO (handled in combinatorial edge handling)
            if ((xfer_state == ST_ACTIVE) && edge_pulse && !edge_is_leading && (bit_cnt == 0)) begin
                if (rf_cnt != 4) begin
                    rf_wr_ptr <= rf_wr_ptr + 2'd1;
                    rf_cnt    <= rf_cnt + 3'd1;
                end
            end
        end
    end

    // Drive the external SCK output (idle level depends on SPE)
    assign sck_o = sck_int;

    // Interrupt output (may be delayed one cycle)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif && spcr_reg[7]; // SPIE is bit7 of SPCR
        end
    end

endmodule
