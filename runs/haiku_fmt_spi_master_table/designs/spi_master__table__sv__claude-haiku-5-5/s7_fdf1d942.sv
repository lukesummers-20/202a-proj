module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       wr;
    logic       rd;

    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);
    assign dout  = mem[rp];
    assign wr    = push & ~full;
    assign rd    = pop & ~empty;

    always_ff @(posedge clk_i) begin
        if (wr) mem[wp] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (wr) wp <= wp + 2'd1;
            if (rd) rp <= rp + 2'd1;
            if (wr && !rd)      cnt <= cnt + 3'd1;
            else if (rd && !wr) cnt <= cnt - 3'd1;
        end
    end
endmodule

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

    // ------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------
    logic [7:0]  spcr_q;
    logic [7:0]  sper_q;
    logic        spif_q;
    logic        wcol_q;
    logic        ack_q;
    logic [7:0]  dat_q;
    logic        busy_q;
    logic [11:0] cnt_q;
    logic [3:0]  edge_q;
    logic        sck_q;
    logic [7:0]  tx_q;
    logic [7:0]  rx_q;
    logic        mosi_q;
    logic [1:0]  tcnt_q;

    logic spe;
    logic cpol;
    logic cpha;
    assign spe  = spcr_q[6];
    assign cpol = spcr_q[3];
    assign cpha = spcr_q[2];

    // Access detected in this cycle (ack is one-cycle pulse per access)
    logic acc;
    assign acc = cyc_i & stb_i & ~ack_q;

    // ------------------------------------------------------------------
    // FIFOs
    // ------------------------------------------------------------------
    logic       wf_push, wf_pop, wf_full, wf_empty;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_full, rf_empty;
    logic [7:0] rf_dout;
    logic [7:0] rf_din;

    // ------------------------------------------------------------------
    // Rate and transfer control
    // ------------------------------------------------------------------
    logic [3:0]  rate_code;
    logic [11:0] hm1;     // half period minus one
    logic        tick;
    logic        done;
    logic        start;

    assign rate_code = {sper_q[1:0], spcr_q[1:0]};

    always_comb begin
        case (rate_code)
            4'd0:    hm1 = 12'd0;
            4'd1:    hm1 = 12'd1;
            4'd2:    hm1 = 12'd3;
            4'd3:    hm1 = 12'd15;
            4'd4:    hm1 = 12'd31;
            4'd5:    hm1 = 12'd7;
            4'd6:    hm1 = 12'd63;
            4'd7:    hm1 = 12'd127;
            4'd8:    hm1 = 12'd255;
            4'd9:    hm1 = 12'd511;
            4'd10:   hm1 = 12'd1023;
            4'd11:   hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase
    end

    assign tick  = busy_q && (cnt_q == hm1);
    assign done  = tick && (edge_q == 4'd15);
    assign start = spe && !busy_q && !wf_empty;

    // FIFO control
    logic wcol_set;
    assign wf_push  = acc && we_i && (adr_i == 2'd2) && spe && !wf_full;
    assign wcol_set = acc && we_i && (adr_i == 2'd2) && spe && wf_full;
    assign wf_pop   = start;
    assign rf_push  = done;
    assign rf_din   = {rx_q[6:0], miso_i};
    assign rf_pop   = acc && !we_i && (adr_i == 2'd2);

    spi_fifo u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (!spe),
        .push  (wf_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wf_dout),
        .full  (wf_full),
        .empty (wf_empty)
    );

    spi_fifo u_rf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (!spe),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rf_din),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    // ------------------------------------------------------------------
    // Read multiplexer
    // ------------------------------------------------------------------
    logic [7:0] rd_val;

    always_comb begin
        case (adr_i)
            2'd0:    rd_val = spcr_q;
            2'd1:    rd_val = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_val = rf_dout;
            2'd3:    rd_val = sper_q;
            default: rd_val = 8'h00;
        endcase
    end

    // ------------------------------------------------------------------
    // Bus and core sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q <= 8'h10;
            sper_q <= 8'h00;
            spif_q <= 1'b0;
            wcol_q <= 1'b0;
            ack_q  <= 1'b0;
            dat_q  <= 8'h00;
            busy_q <= 1'b0;
            cnt_q  <= 12'd0;
            edge_q <= 4'd0;
            sck_q  <= 1'b0;
            tx_q   <= 8'h00;
            rx_q   <= 8'h00;
            mosi_q <= 1'b0;
            tcnt_q <= 2'd0;
        end else begin
            ack_q <= acc;

            // Register accesses
            if (acc) begin
                dat_q <= rd_val;
                if (we_i) begin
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
            end

            if (wcol_set) wcol_q <= 1'b1;

            // Transfer engine
            if (!spe) begin
                busy_q <= 1'b0;
                cnt_q  <= 12'd0;
                edge_q <= 4'd0;
                sck_q  <= cpol;
                tcnt_q <= 2'd0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
            end else begin
                if (start) begin
                    busy_q <= 1'b1;
                    cnt_q  <= 12'd0;
                    edge_q <= 4'd0;
                    tx_q   <= wf_dout;
                    mosi_q <= wf_dout[7];
                end else if (busy_q) begin
                    if (tick) begin
                        cnt_q  <= 12'd0;
                        sck_q  <= ~sck_q;
                        edge_q <= edge_q + 4'd1;

                        // sample miso on trailing edges (odd edge index)
                        if (edge_q[0]) rx_q <= {rx_q[6:0], miso_i};

                        if (!cpha) begin
                            // CPHA=0: next bit put out at trailing edges
                            if (edge_q[0] && (edge_q != 4'd15)) begin
                                tx_q   <= {tx_q[6:0], 1'b0};
                                mosi_q <= tx_q[6];
                            end
                        end else begin
                            // CPHA=1: next bit put out at leading edges
                            if (!edge_q[0] && (edge_q != 4'd0)) begin
                                tx_q   <= {tx_q[6:0], 1'b0};
                                mosi_q <= tx_q[6];
                            end
                        end

                        if (done) begin
                            busy_q <= 1'b0;
                            if (tcnt_q == sper_q[7:6]) begin
                                tcnt_q <= 2'd0;
                                spif_q <= 1'b1;
                            end else begin
                                tcnt_q <= tcnt_q + 2'd1;
                            end
                        end
                    end else begin
                        cnt_q <= cnt_q + 12'd1;
                    end
                end else begin
                    cnt_q  <= 12'd0;
                    edge_q <= 4'd0;
                    sck_q  <= cpol;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Outputs
    // ------------------------------------------------------------------
    assign ack_o  = ack_q;
    assign dat_o  = dat_q;
    assign inta_o = spif_q & spcr_q[7];
    assign sck_o  = sck_q & spe;
    assign mosi_o = mosi_q;

endmodule
