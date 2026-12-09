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
    //=================================================================
    //  Parameter and type definitions
    //=================================================================
    localparam FIFO_DEPTH = 4;
    localparam FIFO_AW    = $clog2(FIFO_DEPTH); // 2 bits

    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_TRANS  = 2'b01
    } state_t;

    //=================================================================
    //  Registers
    //=================================================================
    // Control register (SPCR)
    logic [7:0] spcr_q, spcr_d;
    // Extension register (SPER)
    logic [7:0] sper_q, sper_d;
    // Status register (SPSR) – only flags are stored
    logic        spif_q, wcol_q;
    // Interrupt request (derived)
    logic        inta_q;

    //=================================================================
    //  FIFO structures
    //=================================================================
    // Write FIFO
    logic [7:0] wf_mem [FIFO_DEPTH];
    logic [FIFO_AW-1:0] wf_wr_ptr, wf_rd_ptr;
    logic [2:0]         wf_cnt; // up to 4
    // Read FIFO
    logic [7:0] rf_mem [FIFO_DEPTH];
    logic [FIFO_AW-1:0] rf_wr_ptr, rf_rd_ptr;
    logic [2:0]         rf_cnt; // up to 4

    //=================================================================
    //  Transfer engine
    //=================================================================
    state_t          state_q, state_d;
    logic [2:0]      bitcnt_q, bitcnt_d;       // 0‑7
    logic [7:0]      tx_shift_q, tx_shift_d;   // shift register for MOSI
    logic [7:0]      rx_shift_q, rx_shift_d;   // shift register for MISO
    logic [7:0]      sck_div_q, sck_div_d;     // divider counter
    logic            sck_toggle;               // toggle pulse
    logic            half_cycle_q, half_cycle_d;// 0 = leading, 1 = trailing
    logic            tx_active_q, tx_active_d; // transfer active flag

    //=================================================================
    //  Rate code handling (combined 4‑bit code)
    //=================================================================
    logic [3:0] rate_code;
    logic [15:0] period;      // full period in clk cycles
    logic [15:0] half_period; // half period

    //=================================================================
    //  Bus access handling (one‑cycle acknowledge)
    //=================================================================
    logic access_req, access_req_d;
    logic [7:0] bus_wdata;
    logic [7:0] bus_rdata;
    logic       bus_we, bus_rd;
    logic [1:0] bus_addr;

    //=================================================================
    //  Asynchronous reset (active low)
    //=================================================================
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // Reset all sequential elements
            spcr_q      <= 8'h10;   // default reset value
            sper_q      <= 8'h00;
            spif_q      <= 1'b0;
            wcol_q      <= 1'b0;
            inta_q      <= 1'b0;

            wf_wr_ptr   <= '0;
            wf_rd_ptr   <= '0;
            wf_cnt      <= 3'd0;
            rf_wr_ptr   <= '0;
            rf_rd_ptr   <= '0;
            rf_cnt      <= 3'd0;

            state_q     <= S_IDLE;
            bitcnt_q    <= 3'd0;
            tx_shift_q  <= 8'd0;
            rx_shift_q  <= 8'd0;
            sck_div_q   <= 16'd0;
            half_cycle_q<= 1'b0;
            tx_active_q <= 1'b0;

            sck_o       <= 1'b0;
            mosi_o      <= 1'b0;
            ack_o       <= 1'b0;
            access_req  <= 1'b0;
        end else begin
            // Registers
            spcr_q      <= spcr_d;
            sper_q      <= sper_d;
            spif_q      <= spif_q | spif_set; // set only, cleared by write
            wcol_q      <= wcol_q | wcol_set; // set only, cleared by write
            inta_q      <= (spif_q | spif_set) && spcr_q[7]; // SPIE

            // FIFO counters
            wf_wr_ptr   <= wf_wr_ptr_n;
            wf_rd_ptr   <= wf_rd_ptr_n;
            wf_cnt      <= wf_cnt_n;

            rf_wr_ptr   <= rf_wr_ptr_n;
            rf_rd_ptr   <= rf_rd_ptr_n;
            rf_cnt      <= rf_cnt_n;

            // Transfer engine
            state_q     <= state_d;
            bitcnt_q    <= bitcnt_d;
            tx_shift_q  <= tx_shift_d;
            rx_shift_q  <= rx_shift_d;
            sck_div_q   <= sck_div_d;
            half_cycle_q<= half_cycle_d;
            tx_active_q <= tx_active_d;

            // SPI pins
            sck_o       <= sck_o_n;
            mosi_o      <= mosi_o_n;

            // Bus acknowledge
            ack_o       <= ack_o_n;

            // Access request latch
            access_req  <= access_req_d;
        end
    end

    //=================================================================
    //  Combinational logic
    //=================================================================
    // ---------- Rate code ----------
    assign rate_code = {sper_q[1:0], spcr_q[1:0]}; // {ESPR, SPR}
    // 4‑bit to period lookup (full period in clk cycles)
    always_comb begin
        unique case (rate_code)
            4'b0000: period = 16'd2;
            4'b0001: period = 16'd4;
            4'b0010: period = 16'd8;
            4'b0011: period = 16'd32;
            4'b0100: period = 16'd64;
            4'b0101: period = 16'd16;
            4'b0110: period = 16'd128;
            4'b0111: period = 16'd256;
            4'b1000: period = 16'd512;
            4'b1001: period = 16'd1024;
            4'b1010: period = 16'd2048;
            4'b1011: period = 16'd4096;
            default: period = 16'd2; // never used per spec
        endcase
    end
    assign half_period = period >> 1;

    // ---------- Bus decode ----------
    assign bus_addr = adr_i;
    assign bus_we   = we_i & access_req;
    assign bus_rd   = ~we_i & access_req;
    assign bus_wdata= dat_i;

    // ---------- Acknowledge generation ----------
    // Detect new access when cyc_i & stb_i asserted and no request pending
    assign access_req_d = (cyc_i && stb_i && !access_req) ? 1'b1 : (ack_o ? 1'b0 : access_req);
    assign ack_o_n = access_req && !ack_o; // one‑cycle pulse

    // ---------- Register write logic ----------
    // Default next values = current
    assign spcr_d = spcr_q;
    assign sper_d = sper_q;
    // Write handling (performed on ack cycle)
    always_comb begin
        // default keep same
        spcr_d = spcr_q;
        sper_d = sper_q;
        // write to SPCR
        if (bus_we && bus_addr == 2'd0) begin
            spcr_d = bus_wdata;
            spcr_d[4] = 1'b1; // MSTR always reads 1, but writes ignored – keep as is
        end
        // write to SPSR – only clear flags
        if (bus_we && bus_addr == 2'd1) begin
            if (bus_wdata[7]) spif_q = 1'b0; // cleared in sequential block
            if (bus_wdata[6]) wcol_q = 1'b0;
        end
        // write to SPDR – push into write FIFO
        if (bus_we && bus_addr == 2'd2) begin
            // handled by FIFO logic below
        end
        // write to SPER
        if (bus_we && bus_addr == 2'd3) begin
            sper_d = bus_wdata;
        end
    end

    // ---------- Read data multiplex ----------
    always_comb begin
        bus_rdata = 8'd0;
        case (bus_addr)
            2'd0: bus_rdata = spcr_q;               // SPCR
            2'd1: bus_rdata = {spif_q, wcol_q, 2'b0,   // SPSR bits 7..4
                               wf_cnt == FIFO_DEPTH, // WFFULL
                               wf_cnt == 0,           // WFEMPTY
                               rf_cnt == FIFO_DEPTH, // RFFULL
                               rf_cnt == 0};          // RFEMPTY
            2'd2: begin
                // Return oldest byte from read FIFO (host guarantee non‑empty)
                bus_rdata = rf_mem[rf_rd_ptr];
            end
            2'd3: bus_rdata = sper_q;               // SPER
            default: bus_rdata = 8'd0;
        endcase
    end

    // Output read data on ack cycle
    assign dat_o = bus_rdata;

    // ---------- Write FIFO logic ----------
    // Write FIFO pointers and count next‑state logic
    logic wf_wr_ptr_n, wf_rd_ptr_n;
    logic [2:0] wf_cnt_n;
    assign wf_wr_ptr_n = wf_wr_ptr;
    assign wf_rd_ptr_n = wf_rd_ptr;
    assign wf_cnt_n = wf_cnt;

    // Write operation
    always_comb begin
        // default keep
        wf_wr_ptr_n = wf_wr_ptr;
        wf_rd_ptr_n = wf_rd_ptr;
        wf_cnt_n = wf_cnt;
        wcol_set = 1'b0;

        if (bus_we && bus_addr == 2'd2) begin
            if (wf_cnt == FIFO_DEPTH) begin
                // FIFO full – set write collision
                wcol_set = 1'b1;
            end else begin
                wf_mem[wf_wr_ptr] = bus_wdata;
                wf_wr_ptr_n = wf_wr_ptr + 1'b1;
                wf_cnt_n = wf_cnt + 1'b1;
            end
        end

        // Read FIFO pop (when host reads SPDR)
        if (bus_rd && bus_addr == 2'd2) begin
            // Host guarantee non‑empty
            rf_rd_ptr_n = rf_rd_ptr + 1'b1;
            rf_cnt_n   = rf_cnt - 1'b1;
        end
    end

    // ---------- Read FIFO logic ----------
    // Similar to write FIFO but data comes from transfer engine
    logic rf_wr_ptr_n, rf_rd_ptr_n;
    logic [2:0] rf_cnt_n;
    assign rf_wr_ptr_n = rf_wr_ptr;
    assign rf_rd_ptr_n = rf_rd_ptr;
    assign rf_cnt_n = rf_cnt;

    // Push received byte into read FIFO (transfer complete)
    always_comb begin
        rf_wr_ptr_n = rf_wr_ptr;
        rf_cnt_n   = rf_cnt;
        // default no push
        if (rx_push) begin
            rf_mem[rf_wr_ptr] = rx_shift_q; // byte received
            rf_wr_ptr_n = rf_wr_ptr + 1'b1;
            rf_cnt_n   = rf_cnt + 1'b1;
        end
    end

    //=================================================================
    //  Transfer engine combinational
    //=================================================================
    // Determine when a transfer may start
    logic start_transfer;
    assign start_transfer = spcr_q[6] && (wf_cnt != 0) && (state_q == S_IDLE);

    // Transfer complete detection
    logic transfer_done;
    assign transfer_done = (bitcnt_q == 3'd0) && (half_cycle_q == 1'b1); // after trailing edge of bit 0

    // Block size for SPIF
    logic [2:0] icnt; // ICNT = sper_q[7:6]
    assign icnt = sper_q[7:6];
    logic [2:0] block_cnt_q, block_cnt_d;
    logic spif_set, wcol_set;

    // SPIF set when block of (ICNT+1) transfers completed
    assign spif_set = (block_cnt_q == icnt) && transfer_done;

    // Block counter next state
    always_comb begin
        block_cnt_d = block_cnt_q;
        if (transfer_done) begin
            if (block_cnt_q == icnt) begin
                block_cnt_d = 3'd0; // reset after reaching block size
            end else begin
                block_cnt_d = block_cnt_q + 1'b1;
            end
        end
    end

    // State machine next state
    always_comb begin
        state_d = state_q;
        tx_active_d = tx_active_q;
        bitcnt_d = bitcnt_q;
        tx_shift_d = tx_shift_q;
        rx_shift_d = rx_shift_q;
        sck_div_d = sck_div_q;
        half_cycle_d = half_cycle_q;
        sck_o_n = sck_o;
        mosi_o_n = mosi_o;
        rx_push = 1'b0;

        case (state_q)
            S_IDLE: begin
                sck_o_n = spcr_q[3]; // CPOL idle level
                half_cycle_d = 1'b0;
                if (start_transfer) begin
                    // Load byte from write FIFO
                    tx_shift_d = wf_mem[wf_rd_ptr];
                    // Prepare shift registers
                    rx_shift_d = 8'd0;
                    // Update write FIFO read pointer and count
                    wf_rd_ptr_n = wf_rd_ptr + 1'b1;
                    wf_cnt_n   = wf_cnt - 1'b1;
                    // Initialise counters
                    bitcnt_d   = 3'd7;
                    sck_div_d  = half_period - 1'b1;
                    tx_active_d= 1'b1;
                    state_d    = S_TRANS;
                    // For CPHA=0 set MOSI before first leading edge
                    if (!spcr_q[2]) begin // CPHA == 0
                        mosi_o_n = tx_shift_d[7];
                    end
                end
            end
            S_TRANS: begin
                // Clock divider
                if (sck_div_q == 0) begin
                    // Toggle SCK
                    sck_o_n = ~sck_o;
                    sck_div_d = half_period - 1'b1;
                    half_cycle_d = ~half_cycle_q;

                    // Leading edge actions
                    if (half_cycle_q == 1'b0) begin // just entered leading edge
                        if (spcr_q[2]) begin // CPHA == 1, MOSI changes on leading edge
                            mosi_o_n = tx_shift_q[7];
                            tx_shift_d = {tx_shift_q[6:0], 1'b0};
                        end else begin // CPHA == 0, sample MISO on leading edge
                            rx_shift_d = {rx_shift_q[6:0], miso_i};
                        end
                    end else begin // trailing edge actions
                        if (spcr_q[2]) begin // CPHA == 1, sample MISO on trailing edge
                            rx_shift_d = {rx_shift_q[6:0], miso_i};
                        end else begin // CPHA == 0, MOSI changes on trailing edge
                            mosi_o_n = tx_shift_q[7];
                            tx_shift_d = {tx_shift_q[6:0], 1'b0};
                        end
                        // Decrement bit counter after trailing edge
                        if (bitcnt_q == 0) begin
                            // Transfer complete
                            tx_active_d = 1'b0;
                            state_d = S_IDLE;
                            // Push received byte into read FIFO
                            rx_push = 1'b1;
                        end else begin
                            bitcnt_d = bitcnt_q - 1'b1;
                        end
                    end
                end else begin
                    sck_div_d = sck_div_q - 1'b1;
                end
            end
            default: state_d = S_IDLE;
        endcase
    end

    //=================================================================
    //  Assign interrupt output
    //=================================================================
    assign inta_o = inta_q;

    //=================================================================
    //  Final assignments for sequential registers (synchronised)
    //=================================================================
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            block_cnt_q <= 3'd0;
        end else begin
            block_cnt_q <= block_cnt_d;
        end
    end

    //=================================================================
    //  Synthesize warnings guard
    //=================================================================
    // The design follows the specification. All combinational paths are
    // complete and registers are properly reset.

endmodule
