module spi_master_fifo (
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

    always_comb begin
        full  = (cnt == 3'd4);
        empty = (cnt == 3'd0);
        dout  = mem[rp];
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
            if (push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (pop) begin
                rp <= rp + 2'd1;
            end
            if (push && !pop)
                cnt <= cnt + 3'd1;
            else if (pop && !push)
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

    function automatic logic [11:0] half_period(input logic [3:0] code);
        case (code)
            4'd0:    half_period = 12'd1;
            4'd1:    half_period = 12'd2;
            4'd2:    half_period = 12'd4;
            4'd3:    half_period = 12'd16;
            4'd4:    half_period = 12'd32;
            4'd5:    half_period = 12'd8;
            4'd6:    half_period = 12'd64;
            4'd7:    half_period = 12'd128;
            4'd8:    half_period = 12'd256;
            4'd9:    half_period = 12'd512;
            4'd10:   half_period = 12'd1024;
            4'd11:   half_period = 12'd2048;
            default: half_period = 12'd1;
        endcase
    endfunction

    logic [7:0]  spcr, sper, spcr_n, sper_n;
    logic        spe_n;
    logic        spe, cpol, cpha;
    logic [1:0]  spr, espr, icnt;
    logic        spif, wcol, ack_q, busy;
    logic        acc, wr, rd;
    logic [1:0]  xcnt;
    logic [3:0]  eidx;
    logic [11:0] cnt, hp;
    logic        tick, last, sample, outedge, new_byte;
    logic [7:0]  tx_sh, rx_sh, rx_next, rx_byte, status;

    logic        wf_push, wf_pop, wf_clr, wf_full, wf_empty;
    logic [7:0]  wf_dout;
    logic        rf_push, rf_pop, rf_clr, rf_full, rf_empty;
    logic [7:0]  rf_dout;

    spi_master_fifo u_wf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(wf_clr),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .full(wf_full), .empty(wf_empty)
    );

    spi_master_fifo u_rf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(rf_clr),
        .push(rf_push), .pop(rf_pop), .din(rx_byte),
        .dout(rf_dout), .full(rf_full), .empty(rf_empty)
    );

    always_comb begin
        acc = cyc_i & stb_i & ~ack_q;
        wr  = acc & we_i;
        rd  = acc & ~we_i;

        spe  = spcr[6];
        cpol = spcr[3];
        cpha = spcr[2];
        spr  = spcr[1:0];
        espr = sper[1:0];
        icnt = sper[7:6];
        hp   = half_period({espr, spr});

        tick    = busy && (cnt == (hp - 12'd1));
        last    = (eidx == 4'd15);
        sample  = cpha ? eidx[0] : ~eidx[0];
        outedge = cpha ? ~eidx[0] : eidx[0];

        rx_next = {rx_sh[6:0], miso_i};
        rx_byte = sample ? rx_next : rx_sh;

        spcr_n = spcr;
        sper_n = sper;
        if (wr && adr_i == 2'd0) spcr_n = {dat_i[7:5], 1'b1, dat_i[3:0]};
        if (wr && adr_i == 2'd3) sper_n = dat_i;
        spe_n = spcr_n[6];

        new_byte = spe_n && !wf_empty && (!busy || (tick && last));

        wf_clr  = !spe_n;
        rf_clr  = !spe_n;
        wf_push = wr && (adr_i == 2'd2) && spe && !wf_full;
        wf_pop  = new_byte;
        rf_push = tick && last && spe_n;
        rf_pop  = rd && (adr_i == 2'd2) && !rf_empty;

        status = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
    end

    assign inta_o = spif & spcr[7];
    assign ack_o  = ack_q;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_q  <= 1'b0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            xcnt   <= 2'd0;
            busy   <= 1'b0;
            cnt    <= 12'd0;
            eidx   <= 4'd0;
            tx_sh  <= 8'd0;
            rx_sh  <= 8'd0;
            mosi_o <= 1'b0;
            sck_o  <= 1'b0;
            dat_o  <= 8'd0;
        end else begin
            ack_q <= acc;
            spcr  <= spcr_n;
            sper  <= sper_n;

            if (rd) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= status;
                    2'd2: dat_o <= rf_dout;
                    2'd3: dat_o <= sper;
                endcase
            end

            if (!spe_n) begin
                // Core disabled: abandon transfer, clear flags and counters
                busy  <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                xcnt  <= 2'd0;
                sck_o <= 1'b0;
            end else begin
                // Status register writes (clear flags)
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                // Write to SPDR while full sets WCOL
                if (wr && (adr_i == 2'd2) && spe && wf_full)
                    wcol <= 1'b1;

                if (tick) begin
                    cnt    <= 12'd0;
                    eidx   <= eidx + 4'd1;
                    sck_o  <= (eidx[0] == 1'b0) ? ~cpol : cpol;
                    if (sample)
                        rx_sh <= rx_next;
                    if (outedge) begin
                        tx_sh  <= tx_sh << 1;
                        mosi_o <= cpha ? tx_sh[7] : tx_sh[6];
                    end
                    if (last) begin
                        if (xcnt == icnt) begin
                            xcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            xcnt <= xcnt + 2'd1;
                        end
                        if (!new_byte)
                            busy <= 1'b0;
                    end
                end else if (busy) begin
                    cnt <= cnt + 12'd1;
                end else begin
                    sck_o <= cpol;
                    if (new_byte) begin
                        busy <= 1'b1;
                        cnt  <= 12'd0;
                        eidx <= 4'd0;
                    end
                end

                if (new_byte) begin
                    tx_sh  <= wf_dout;
                    if (!cpha) mosi_o <= wf_dout[7];
                    eidx   <= 4'd0;
                end
            end
        end
    end

endmodule
