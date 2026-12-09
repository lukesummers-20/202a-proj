module spi_fifo (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       flush,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] rp, wp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign dout    = mem[rp];
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else if (flush) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop)
                rp <= rp + 2'd1;
            if (do_push && !do_pop)
                cnt <= cnt + 3'd1;
            else if (do_pop && !do_push)
                cnt <= cnt - 3'd1;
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

    // ---------------- registers ----------------
    logic       spie, spe, rsv5, cpol, cpha;
    logic [1:0] spr;
    logic [1:0] icnt;
    logic [3:0] rsv_er;
    logic [1:0] espr;
    logic       spif, wcol;
    logic       ack_q;
    logic [7:0] dat_q;

    // engine state
    logic        busy;
    logic [3:0]  edge_k;
    logic [10:0] hcnt;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic        mosi_r, sck_r;
    logic [1:0]  xcnt;

    // ---------------- FIFOs ----------------
    logic       wf_push, wf_pop, wf_full, wf_empty;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_full, rf_empty;
    logic [7:0] rf_dout;
    logic [7:0] rf_din;
    logic       flush;

    assign flush = ~spe;

    spi_fifo u_wf (
        .clk   (clk_i),
        .rst_n (rst_i),
        .flush (flush),
        .push  (wf_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wf_dout),
        .full  (wf_full),
        .empty (wf_empty)
    );

    spi_fifo u_rf (
        .clk   (clk_i),
        .rst_n (rst_i),
        .flush (flush),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rf_din),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    // ---------------- bus access ----------------
    logic acc, wr, rd;
    assign acc = cyc_i & stb_i & ~ack_q;
    assign wr  = acc & we_i;
    assign rd  = acc & ~we_i;

    assign wf_push = wr && (adr_i == 2'd2) && spe && !wf_full;
    assign rf_pop  = rd && (adr_i == 2'd2) && !rf_empty;

    logic [7:0] rd_val;
    always_comb begin
        case (adr_i)
            2'd0:    rd_val = {spie, spe, rsv5, 1'b1, cpol, cpha, spr};
            2'd1:    rd_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_val = rf_dout;
            default: rd_val = {icnt, rsv_er, espr};
        endcase
    end

    // ---------------- rate / half period ----------------
    logic [10:0] hmax;   // half period - 1
    always_comb begin
        case ({espr, spr})
            4'b0000: hmax = 11'd0;
            4'b0001: hmax = 11'd1;
            4'b0010: hmax = 11'd3;
            4'b0011: hmax = 11'd15;
            4'b0100: hmax = 11'd31;
            4'b0101: hmax = 11'd7;
            4'b0110: hmax = 11'd63;
            4'b0111: hmax = 11'd127;
            4'b1000: hmax = 11'd255;
            4'b1001: hmax = 11'd511;
            4'b1010: hmax = 11'd1023;
            4'b1011: hmax = 11'd2047;
            default: hmax = 11'd0;
        endcase
    end

    // ---------------- engine events ----------------
    logic ev, last, start_new;
    assign ev        = busy && (hcnt == hmax);
    assign last      = ev && (edge_k == 4'd15);
    assign start_new = spe && !wf_empty && (!busy || last);
    assign wf_pop    = start_new;

    assign rf_push = last;
    assign rf_din  = {rx_sh[6:0], miso_i};

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spie   <= 1'b0;
            spe    <= 1'b0;
            rsv5   <= 1'b0;
            cpol   <= 1'b0;
            cpha   <= 1'b0;
            spr    <= 2'd0;
            icnt   <= 2'd0;
            rsv_er <= 4'd0;
            espr   <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_q  <= 1'b0;
            dat_q  <= 8'd0;
            busy   <= 1'b0;
            edge_k <= 4'd0;
            hcnt   <= 11'd0;
            tx_sh  <= 8'd0;
            rx_sh  <= 8'd0;
            mosi_r <= 1'b0;
            sck_r  <= 1'b0;
            xcnt   <= 2'd0;
        end else begin
            ack_q <= acc;

            if (rd)
                dat_q <= rd_val;

            // register writes
            if (wr) begin
                case (adr_i)
                    2'd0: begin
                        spie <= dat_i[7];
                        spe  <= dat_i[6];
                        rsv5 <= dat_i[5];
                        cpol <= dat_i[3];
                        cpha <= dat_i[2];
                        spr  <= dat_i[1:0];
                    end
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: begin
                        icnt   <= dat_i[7:6];
                        rsv_er <= dat_i[5:2];
                        espr   <= dat_i[1:0];
                    end
                    default: ;
                endcase
            end

            if (wr && (adr_i == 2'd2) && spe && wf_full)
                wcol <= 1'b1;

            // transfer engine
            if (!spe) begin
                busy   <= 1'b0;
                sck_r  <= 1'b0;
                xcnt   <= 2'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
            end else begin
                if (!busy)
                    sck_r <= cpol;

                if (busy) begin
                    if (ev) begin
                        hcnt   <= 11'd0;
                        sck_r  <= ~sck_r;
                        edge_k <= edge_k + 4'd1;

                        if (!edge_k[0]) begin
                            // leading edge
                            if (cpha) begin
                                mosi_r <= tx_sh[7];
                                tx_sh  <= tx_sh << 1;
                            end
                        end else begin
                            // trailing edge: sample miso
                            rx_sh <= {rx_sh[6:0], miso_i};
                            if (!cpha && (edge_k != 4'd15)) begin
                                mosi_r <= tx_sh[7];
                                tx_sh  <= tx_sh << 1;
                            end
                        end

                        if (last) begin
                            if (xcnt == icnt) begin
                                xcnt <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                xcnt <= xcnt + 2'd1;
                            end
                            if (wf_empty)
                                busy <= 1'b0;
                        end
                    end else begin
                        hcnt <= hcnt + 11'd1;
                    end
                end

                if (start_new) begin
                    busy   <= 1'b1;
                    hcnt   <= 11'd0;
                    edge_k <= 4'd0;
                    if (!cpha) mosi_r <= wf_dout[7];
                    tx_sh  <= cpha ? wf_dout : {wf_dout[6:0], 1'b0};
                end
            end
        end
    end

    assign dat_o  = dat_q;
    assign ack_o  = ack_q;
    assign inta_o = spif & spie;
    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

endmodule
