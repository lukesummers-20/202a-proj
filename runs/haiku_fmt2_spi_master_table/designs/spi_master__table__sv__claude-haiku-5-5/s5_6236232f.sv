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

    // ----------------------------------------------------------------
    // Registers
    // ----------------------------------------------------------------
    logic [7:0]  spcr_q, sper_q;
    logic        spif_q, wcol_q;
    logic [1:0]  blk_q;
    logic        busy_q;
    logic [3:0]  ev_q;
    logic [11:0] cnt_q;
    logic        sck_q, mosi_q;
    logic [7:0]  txs_q, rx_q;
    logic        ack_q;
    logic [7:0]  dat_q;

    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_wp, wf_rp;
    logic [2:0] wf_cnt;

    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_wp, rf_rp;
    logic [2:0] rf_cnt;

    // ----------------------------------------------------------------
    // Derived signals
    // ----------------------------------------------------------------
    wire spe   = spcr_q[6];
    wire cpol  = spcr_q[3];
    wire cpha  = spcr_q[2];

    wire wf_full  = (wf_cnt == 3'd4);
    wire wf_empty = (wf_cnt == 3'd0);
    wire rf_full  = (rf_cnt == 3'd4);
    wire rf_empty = (rf_cnt == 3'd0);

    logic [11:0] half;
    always_comb begin
        case ({sper_q[1:0], spcr_q[1:0]})
            4'd0:    half = 12'd1;
            4'd1:    half = 12'd2;
            4'd2:    half = 12'd4;
            4'd3:    half = 12'd16;
            4'd4:    half = 12'd32;
            4'd5:    half = 12'd8;
            4'd6:    half = 12'd64;
            4'd7:    half = 12'd128;
            4'd8:    half = 12'd256;
            4'd9:    half = 12'd512;
            4'd10:   half = 12'd1024;
            4'd11:   half = 12'd2048;
            default: half = 12'd1;
        endcase
    end

    wire acc     = cyc_i & stb_i & ~ack_q;
    wire bus_wr  = acc & we_i;
    wire bus_rd  = acc & ~we_i;

    wire fire    = busy_q & spe & (cnt_q == half - 12'd1);
    wire done    = fire & (ev_q == 4'd15);
    wire start   = spe & ~busy_q & ~wf_empty;

    wire wr_push = bus_wr & (adr_i == 2'd2) & spe & ~wf_full;
    wire wr_col  = bus_wr & (adr_i == 2'd2) & spe & wf_full;
    wire rf_pop  = bus_rd & (adr_i == 2'd2) & ~rf_empty;
    wire rf_push = done & ~rf_full;

    wire [7:0] spsr_val = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

    logic [7:0] rdat;
    always_comb begin
        case (adr_i)
            2'd0:    rdat = spcr_q;
            2'd1:    rdat = spsr_val;
            2'd2:    rdat = rf_empty ? 8'h00 : rf_mem[rf_rp];
            default: rdat = sper_q;
        endcase
    end

    // ----------------------------------------------------------------
    // FIFO storage (no reset needed)
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i) begin
        if (wr_push) wf_mem[wf_wp] <= dat_i;
        if (rf_push) rf_mem[rf_wp] <= {rx_q[6:0], miso_i};
    end

    // ----------------------------------------------------------------
    // Main sequential logic
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q  <= 8'h10;
            sper_q  <= 8'h00;
            spif_q  <= 1'b0;
            wcol_q  <= 1'b0;
            blk_q   <= 2'd0;
            busy_q  <= 1'b0;
            ev_q    <= 4'd0;
            cnt_q   <= 12'd0;
            sck_q   <= 1'b0;
            mosi_q  <= 1'b0;
            txs_q   <= 8'd0;
            rx_q    <= 8'd0;
            ack_q   <= 1'b0;
            dat_q   <= 8'd0;
            wf_wp   <= 2'd0;
            wf_rp   <= 2'd0;
            wf_cnt  <= 3'd0;
            rf_wp   <= 2'd0;
            rf_rp   <= 2'd0;
            rf_cnt  <= 3'd0;
        end else begin
            // ---------------- bus interface ----------------
            ack_q <= acc;
            if (acc) dat_q <= rdat;

            if (bus_wr) begin
                case (adr_i)
                    2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif_q <= 1'b0;
                        if (dat_i[6]) wcol_q <= 1'b0;
                    end
                    2'd3: sper_q <= dat_i;
                    default: ;
                endcase
            end

            if (wr_col) wcol_q <= 1'b1;
            if (wr_push) wf_wp <= wf_wp + 2'd1;
            wf_cnt <= wf_cnt + {2'b00, wr_push} - {2'b00, start};

            if (rf_pop) rf_rp <= rf_rp + 2'd1;
            if (rf_push) rf_wp <= rf_wp + 2'd1;
            rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

            // ---------------- transfer engine ----------------
            if (start) begin
                txs_q  <= wf_mem[wf_rp];
                mosi_q <= wf_mem[wf_rp][7];
                wf_rp  <= wf_rp + 2'd1;
                busy_q <= 1'b1;
                ev_q   <= 4'd0;
                cnt_q  <= 12'd0;
            end else if (busy_q && spe) begin
                if (cnt_q == half - 12'd1) begin
                    cnt_q <= 12'd0;
                    ev_q  <= ev_q + 4'd1;
                    sck_q <= ~sck_q;
                    if (!ev_q[0]) begin
                        // leading edge
                        if (cpha) mosi_q <= txs_q[7];
                    end else begin
                        // trailing edge: sample miso, advance data
                        rx_q  <= {rx_q[6:0], miso_i};
                        txs_q <= {txs_q[6:0], 1'b0};
                        if (!cpha && (ev_q != 4'd15)) mosi_q <= txs_q[6];
                        if (ev_q == 4'd15) busy_q <= 1'b0;
                    end
                end else begin
                    cnt_q <= cnt_q + 12'd1;
                end
            end else if (spe) begin
                sck_q <= cpol;
            end

            // ---------------- completion / flags ----------------
            if (done) begin
                if (blk_q == sper_q[7:6]) begin
                    spif_q <= 1'b1;
                    blk_q  <= 2'd0;
                end else begin
                    blk_q <= blk_q + 2'd1;
                end
            end

            // ---------------- disabled state ----------------
            if (!spe) begin
                wf_wp  <= 2'd0;
                wf_rp  <= 2'd0;
                wf_cnt <= 3'd0;
                rf_wp  <= 2'd0;
                rf_rp  <= 2'd0;
                rf_cnt <= 3'd0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
                blk_q  <= 2'd0;
                busy_q <= 1'b0;
                ev_q   <= 4'd0;
                cnt_q  <= 12'd0;
                sck_q  <= 1'b0;
            end
        end
    end

    // ----------------------------------------------------------------
    // Outputs
    // ----------------------------------------------------------------
    assign dat_o  = dat_q;
    assign ack_o  = ack_q;
    assign sck_o  = sck_q;
    assign mosi_o = mosi_q;

    always_comb begin
        inta_o = spif_q & spcr_q[7];
    end

endmodule
