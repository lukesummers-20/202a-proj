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
    logic       do_push;
    logic       do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign dout    = mem[rp];
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;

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
            if (do_push && !do_pop)      cnt <= cnt + 3'd1;
            else if (do_pop && !do_push) cnt <= cnt - 3'd1;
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
    logic [7:0] spcr;
    logic [7:0] sper;
    logic       spe;
    logic       acc;

    logic       busy;
    logic [3:0] e;
    logic [10:0] cnt;
    logic [7:0] txs;
    logic [7:0] rxs;
    logic [1:0] bcnt;
    logic       spif;
    logic       wcol;
    logic [10:0] hm1;

    logic       wf_push, wf_pop, wf_full, wf_empty, wf_clr;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_full, rf_empty, rf_clr;
    logic [7:0] rf_dout;
    logic [7:0] rx_byte;
    logic       tick, last;

    assign spe     = spcr[6];
    assign acc     = cyc_i & stb_i & ~ack_o;
    assign tick    = busy && (cnt == 11'd0);
    assign last    = tick && (e == 4'd15);
    assign rx_byte = {rxs[6:0], miso_i};

    // half period minus one, from rate code {ESPR, SPR}
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hm1 = 11'd0;
            4'b0001: hm1 = 11'd1;
            4'b0010: hm1 = 11'd3;
            4'b0011: hm1 = 11'd15;
            4'b0100: hm1 = 11'd31;
            4'b0101: hm1 = 11'd7;
            4'b0110: hm1 = 11'd63;
            4'b0111: hm1 = 11'd127;
            4'b1000: hm1 = 11'd255;
            4'b1001: hm1 = 11'd511;
            4'b1010: hm1 = 11'd1023;
            4'b1011: hm1 = 11'd2047;
            default: hm1 = 11'd0;
        endcase
    end

    assign wf_clr  = ~spe;
    assign rf_clr  = ~spe;
    assign wf_push = acc && we_i && (adr_i == 2'd2) && spe;
    assign wf_pop  = ~busy && spe && ~wf_empty;
    assign rf_push = last;
    assign rf_pop  = acc && ~we_i && (adr_i == 2'd2) && ~rf_empty;

    spi_fifo u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (wf_clr),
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
        .clr   (rf_clr),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rx_byte),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
            dat_o  <= 8'h00;
            busy   <= 1'b0;
            e      <= 4'd0;
            cnt    <= 11'd0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            txs    <= 8'h00;
            rxs    <= 8'h00;
            bcnt   <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            // ---------------- bus access ----------------
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                    if ((adr_i == 2'd2) && spe && wf_full) wcol <= 1'b1;
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= sper;
                        default: ;
                    endcase
                end
            end

            // ---------------- SPI engine ----------------
            if (!spe) begin
                busy   <= 1'b0;
                e      <= 4'd0;
                cnt    <= 11'd0;
                sck_o  <= 1'b0;
                bcnt   <= 2'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
            end else if (!busy) begin
                sck_o <= spcr[3];
                cnt   <= hm1;
                if (wf_pop) begin
                    busy <= 1'b1;
                    e    <= 4'd0;
                    if (spcr[2]) begin
                        txs <= wf_dout;
                    end else begin
                        mosi_o <= wf_dout[7];
                        txs    <= {wf_dout[6:0], 1'b0};
                    end
                end
            end else begin
                if (cnt != 11'd0) begin
                    cnt <= cnt - 11'd1;
                end else begin
                    cnt   <= hm1;
                    sck_o <= ~sck_o;
                    e     <= e + 4'd1;
                    if (!e[0]) begin
                        // leading edge
                        if (spcr[2]) begin
                            mosi_o <= txs[7];
                            txs    <= {txs[6:0], 1'b0};
                        end
                    end else begin
                        // trailing edge
                        rxs <= {rxs[6:0], miso_i};
                        if (!spcr[2] && (e != 4'd15)) begin
                            mosi_o <= txs[7];
                            txs    <= {txs[6:0], 1'b0};
                        end
                        if (e == 4'd15) begin
                            busy <= 1'b0;
                            e    <= 4'd0;
                            if (bcnt == sper[7:6]) begin
                                bcnt <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                bcnt <= bcnt + 2'd1;
                            end
                        end
                    end
                end
            end
        end
    end
endmodule
