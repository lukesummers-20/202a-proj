module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);
    assign dout    = mem[rp];
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp] <= din;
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
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            if (do_push & ~do_pop)      cnt <= cnt + 3'd1;
            else if (do_pop & ~do_push) cnt <= cnt - 3'd1;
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

    logic [7:0]  spcr_q;
    logic [7:0]  sper_q;
    logic        spif_q;
    logic        wcol_q;
    logic        busy;
    logic [3:0]  ecnt;
    logic [10:0] hcnt;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic [1:0]  bcnt;

    logic        spe;
    logic        spie;
    logic        cpha;
    logic        cpol;
    logic [3:0]  rate;
    logic [10:0] hlen;

    logic        acc;
    logic        wr_spdr;
    logic        rd_spdr;
    logic        start;
    logic        done_evt;
    logic        upd;
    logic        smp;
    logic [7:0]  wf_dout;
    logic [7:0]  rf_dout;
    logic [7:0]  rx_val;
    logic        wf_empty;
    logic        wf_full;
    logic        rf_empty;
    logic        rf_full;
    logic [7:0]  rd_mux;

    assign spe   = spcr_q[6];
    assign spie  = spcr_q[7];
    assign cpha  = spcr_q[2];
    assign cpol  = spcr_q[3];
    assign rate  = {sper_q[1:0], spcr_q[1:0]};

    always_comb begin
        case (rate)
            4'd0:    hlen = 11'd1;
            4'd1:    hlen = 11'd2;
            4'd2:    hlen = 11'd4;
            4'd3:    hlen = 11'd16;
            4'd4:    hlen = 11'd32;
            4'd5:    hlen = 11'd8;
            4'd6:    hlen = 11'd64;
            4'd7:    hlen = 11'd128;
            4'd8:    hlen = 11'd256;
            4'd9:    hlen = 11'd512;
            4'd10:   hlen = 11'd1024;
            4'd11:   hlen = 11'd2048;
            default: hlen = 11'd1;
        endcase
    end

    assign acc      = cyc_i & stb_i & ~ack_o;
    assign wr_spdr  = acc & we_i  & (adr_i == 2'd2);
    assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2);
    assign start    = ~busy & spe & ~wf_empty;
    assign done_evt = busy & (hcnt == 11'd0) & (ecnt == 4'd15);
    assign upd      = cpha ? (~ecnt[0] & (ecnt != 4'd0)) : ecnt[0];
    assign smp      = cpha ? ecnt[0] : ~ecnt[0];
    assign rx_val   = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = spcr_q;
            2'd1:    rd_mux = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_mux = rf_dout;
            default: rd_mux = sper_q;
        endcase
    end

    spi_fifo u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (wr_spdr & spe),
        .pop   (start),
        .din   (dat_i),
        .dout  (wf_dout),
        .empty (wf_empty),
        .full  (wf_full)
    );

    spi_fifo u_rf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (done_evt & spe),
        .pop   (rd_spdr),
        .din   (rx_val),
        .dout  (rf_dout),
        .empty (rf_empty),
        .full  (rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q <= 8'h10;
            sper_q <= 8'h00;
            spif_q <= 1'b0;
            wcol_q <= 1'b0;
            busy   <= 1'b0;
            ecnt   <= 4'd0;
            hcnt   <= 11'd0;
            tx_sh  <= 8'd0;
            rx_sh  <= 8'd0;
            bcnt   <= 2'd0;
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            inta_o <= 1'b0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif_q & spie;

            if (acc) dat_o <= rd_mux;

            // bus register writes
            if (acc & we_i) begin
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

            // write collision
            if (wr_spdr & spe & wf_full) wcol_q <= 1'b1;

            // transfer engine
            if (!spe) begin
                busy   <= 1'b0;
                sck_o  <= 1'b0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
                bcnt   <= 2'd0;
            end else if (!busy) begin
                sck_o <= cpol;
                if (start) begin
                    busy   <= 1'b1;
                    ecnt   <= 4'd0;
                    hcnt   <= hlen - 11'd1;
                    tx_sh  <= wf_dout;
                    mosi_o <= wf_dout[7];
                end
            end else if (hcnt == 11'd0) begin
                hcnt  <= hlen - 11'd1;
                sck_o <= ~sck_o;
                ecnt  <= ecnt + 4'd1;
                if (upd) begin
                    tx_sh  <= {tx_sh[6:0], 1'b0};
                    mosi_o <= tx_sh[6];
                end
                if (smp) rx_sh <= {rx_sh[6:0], miso_i};
                if (done_evt) begin
                    busy <= 1'b0;
                    if (bcnt == sper_q[7:6]) begin
                        bcnt   <= 2'd0;
                        spif_q <= 1'b1;
                    end else begin
                        bcnt <= bcnt + 2'd1;
                    end
                end
            end else begin
                hcnt <= hcnt - 11'd1;
            end
        end
    end

endmodule
