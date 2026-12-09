module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr_i,
    input  logic       push_i,
    input  logic [7:0] din_i,
    input  logic       pop_i,
    output logic [7:0] dout_o,
    output logic       empty_o,
    output logic       full_o
);
    logic [7:0] mem [0:3];
    logic [1:0] rp;
    logic [1:0] wp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign empty_o = (cnt == 3'd0);
    assign full_o  = (cnt == 3'd4);
    assign do_push = push_i && !full_o;
    assign do_pop  = pop_i && !empty_o;
    assign dout_o  = mem[rp];

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp] <= din_i;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr_i) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            if (do_push && !do_pop)      cnt <= cnt + 3'd1;
            else if (do_pop && !do_push) cnt <= cnt - 3'd1;
        end
    end
endmodule

// ---------------------------------------------------------------------------
// SPI master top level
// ---------------------------------------------------------------------------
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
    logic        ack_q;
    logic        inta_q;
    logic [7:0]  dat_q;
    logic        busy;
    logic [3:0]  ev;
    logic [11:0] cnt;
    logic        sck_q;
    logic        mosi_q;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic [1:0]  blk;

    logic        acc;
    logic        spe_n;
    logic        cpol;
    logic        cpha;
    logic [3:0]  code;
    logic [1:0]  icnt;
    logic [11:0] hm1;
    logic        half_end;
    logic        wr_spdr;
    logic        rd_spdr;
    logic        wf_push;
    logic        wf_pop;
    logic        wf_clr;
    logic [7:0]  wf_dout;
    logic        wf_empty;
    logic        wf_full;
    logic        rf_push;
    logic        rf_clr;
    logic [7:0]  rf_dout;
    logic        rf_empty;
    logic        rf_full;
    logic [7:0]  rx_next;

    assign acc     = cyc_i && stb_i && !ack_q;
    assign spe_n   = (acc && we_i && (adr_i == 2'd0)) ? dat_i[6] : spcr_q[6];
    assign cpol    = spcr_q[3];
    assign cpha    = spcr_q[2];
    assign code    = {sper_q[1:0], spcr_q[1:0]};
    assign icnt    = sper_q[7:6];
    assign half_end = (cnt == hm1);

    // half period minus one, in clk cycles, from the rate code
    always_comb begin
        case (code)
            4'b0000: hm1 = 12'd0;
            4'b0001: hm1 = 12'd1;
            4'b0010: hm1 = 12'd3;
            4'b0011: hm1 = 12'd15;
            4'b0100: hm1 = 12'd31;
            4'b0101: hm1 = 12'd7;
            4'b0110: hm1 = 12'd63;
            4'b0111: hm1 = 12'd127;
            4'b1000: hm1 = 12'd255;
            4'b1001: hm1 = 12'd511;
            4'b1010: hm1 = 12'd1023;
            4'b1011: hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase
    end

    assign wr_spdr = acc && we_i && (adr_i == 2'd2) && spcr_q[6];
    assign rd_spdr = acc && !we_i && (adr_i == 2'd2);
    assign wf_push = wr_spdr && !wf_full;
    assign wf_pop  = !busy && spe_n && !wf_empty;
    assign wf_clr  = !spe_n;
    assign rf_push = busy && half_end && (ev == 4'd15) && spe_n;
    assign rf_clr  = !spe_n;
    assign rx_next = {rx_sh[6:0], miso_i};

    spi_fifo u_wfifo (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .clr_i  (wf_clr),
        .push_i (wf_push),
        .din_i  (dat_i),
        .pop_i  (wf_pop),
        .dout_o (wf_dout),
        .empty_o(wf_empty),
        .full_o (wf_full)
    );

    spi_fifo u_rfifo (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .clr_i  (rf_clr),
        .push_i (rf_push),
        .din_i  (rx_next),
        .pop_i  (rd_spdr),
        .dout_o (rf_dout),
        .empty_o(rf_empty),
        .full_o (rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q  <= 8'h10;
            sper_q  <= 8'h00;
            spif_q  <= 1'b0;
            wcol_q  <= 1'b0;
            ack_q   <= 1'b0;
            inta_q  <= 1'b0;
            dat_q   <= 8'h00;
            busy    <= 1'b0;
            ev      <= 4'd0;
            cnt     <= 12'd0;
            sck_q   <= 1'b0;
            mosi_q  <= 1'b0;
            tx_sh   <= 8'h00;
            rx_sh   <= 8'h00;
            blk     <= 2'd0;
        end else begin
            ack_q  <= acc;
            inta_q <= spif_q && spcr_q[7];

            // ---------------- bus access ----------------
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_q <= spcr_q;
                    2'd1: dat_q <= {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                    2'd2: dat_q <= rf_dout;
                    2'd3: dat_q <= sper_q;
                    default: dat_q <= 8'h00;
                endcase
            end

            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif_q <= 1'b0;
                        if (dat_i[6]) wcol_q <= 1'b0;
                    end
                    2'd2: begin
                        if (spcr_q[6] && wf_full) wcol_q <= 1'b1;
                    end
                    2'd3: sper_q <= dat_i;
                    default: ;
                endcase
            end

            // ---------------- SPI engine ----------------
            if (!spe_n) begin
                busy  <= 1'b0;
                sck_q <= 1'b0;
                ev    <= 4'd0;
                cnt   <= 12'd0;
                blk   <= 2'd0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
            end else if (!busy) begin
                sck_q <= cpol;
                cnt   <= 12'd0;
                ev    <= 4'd0;
                if (!wf_empty) begin
                    busy   <= 1'b1;
                    tx_sh  <= wf_dout;
                    mosi_q <= wf_dout[7];
                end
            end else begin
                if (half_end) begin
                    cnt   <= 12'd0;
                    ev    <= ev + 4'd1;
                    // even event index = leading edge (away from CPOL)
                    sck_q <= ev[0] ? cpol : ~cpol;

                    if (!cpha) begin
                        // CPHA = 0: change mosi at trailing edges
                        if (ev[0] && (ev != 4'd15)) begin
                            mosi_q <= tx_sh[6];
                            tx_sh  <= tx_sh << 1;
                        end
                    end else begin
                        // CPHA = 1: change mosi at leading edges
                        if (!ev[0]) begin
                            mosi_q <= tx_sh[7];
                        end else begin
                            tx_sh <= tx_sh << 1;
                        end
                    end

                    // sample miso at trailing edges
                    if (ev[0]) rx_sh <= rx_next;

                    if (ev == 4'd15) begin
                        busy <= 1'b0;
                        if (blk == icnt) begin
                            spif_q <= 1'b1;
                            blk    <= 2'd0;
                        end else begin
                            blk <= blk + 2'd1;
                        end
                    end
                end else begin
                    cnt <= cnt + 12'd1;
                end
            end
        end
    end

    assign ack_o  = ack_q;
    assign dat_o  = dat_q;
    assign inta_o = inta_q;
    assign sck_o  = sck_q;
    assign mosi_o = mosi_q;

endmodule
