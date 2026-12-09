module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr_i,
    input  logic       push_i,
    input  logic       pop_i,
    input  logic [7:0] din_i,
    output logic [7:0] dout_o,
    output logic       full_o,
    output logic       empty_o
);
    logic [7:0] mem [0:3];
    logic [1:0] rd_p;
    logic [1:0] wr_p;
    logic [2:0] count;
    logic       do_push;
    logic       do_pop;

    assign full_o  = (count == 3'd4);
    assign empty_o = (count == 3'd0);
    assign do_push = push_i & ~full_o;
    assign do_pop  = pop_i & ~empty_o;
    assign dout_o  = mem[rd_p];

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wr_p] <= din_i;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rd_p  <= 2'd0;
            wr_p  <= 2'd0;
            count <= 3'd0;
        end else if (clr_i) begin
            rd_p  <= 2'd0;
            wr_p  <= 2'd0;
            count <= 3'd0;
        end else begin
            if (do_push) wr_p <= wr_p + 2'd1;
            if (do_pop)  rd_p <= rd_p + 2'd1;
            if (do_push && !do_pop)      count <= count + 3'd1;
            else if (do_pop && !do_push) count <= count - 3'd1;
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
    logic        spif;
    logic        wcol;
    logic        busy;
    logic        sck_r;
    logic [3:0]  e;
    logic [11:0] cnt;
    logic [11:0] hm1;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic [1:0]  blk;

    logic        wf_full, wf_empty, rf_full, rf_empty;
    logic [7:0]  wf_dout, rf_dout;
    logic        bus_acc, wr_spdr, rd_spdr;
    logic        wf_push, wf_pop, rf_push;
    logic        start, sample_now, out_now;
    logic [7:0]  rf_din;
    logic        spe_q, cpol, cpha;
    logic [1:0]  icnt;
    logic [3:0]  rate;

    assign spe_q  = spcr_q[6];
    assign cpol   = spcr_q[3];
    assign cpha   = spcr_q[2];
    assign icnt   = sper_q[7:6];
    assign rate   = {sper_q[1:0], spcr_q[1:0]};

    always_comb begin
        case (rate)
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

    assign bus_acc  = cyc_i & stb_i & ~ack_o;
    assign wr_spdr  = bus_acc & we_i  & (adr_i == 2'd2);
    assign rd_spdr  = bus_acc & ~we_i & (adr_i == 2'd2);
    assign wf_push  = wr_spdr & spe_q & ~wf_full;
    assign start    = ~busy & spe_q & ~wf_empty;
    assign wf_pop   = start;
    assign rf_push  = busy & spe_q & (cnt == hm1) & (e == 4'd15);
    assign sample_now = (e[0] == cpha);
    assign out_now    = (e[0] != cpha) & (e != 4'd15);
    assign rf_din   = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

    assign sck_o = sck_r & spe_q;

    spi_fifo wfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr_i (~spe_q),
        .push_i(wf_push),
        .pop_i (wf_pop),
        .din_i (dat_i),
        .dout_o(wf_dout),
        .full_o(wf_full),
        .empty_o(wf_empty)
    );

    spi_fifo rfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr_i (~spe_q),
        .push_i(rf_push),
        .pop_i (rd_spdr),
        .din_i (rf_din),
        .dout_o(rf_dout),
        .full_o(rf_full),
        .empty_o(rf_empty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q <= 8'h10;
            sper_q <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            sck_r  <= 1'b0;
            mosi_o <= 1'b0;
            busy   <= 1'b0;
            e      <= 4'd0;
            cnt    <= 12'd0;
            tx_sh  <= 8'h00;
            rx_sh  <= 8'h00;
            blk    <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
        end else begin
            ack_o  <= 1'b0;
            inta_o <= spif & spcr_q[7];

            // bus access
            if (bus_acc) begin
                ack_o <= 1'b1;
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr_q <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: sper_q <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr_q | 8'h10;
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= sper_q;
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            // write collision
            if (wr_spdr & spe_q & wf_full) wcol <= 1'b1;

            // transfer engine and block counting
            if (!spe_q) begin
                busy <= 1'b0;
                sck_r <= 1'b0;
                cnt   <= 12'd0;
                e     <= 4'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                blk   <= 2'd0;
            end else if (!busy) begin
                sck_r <= cpol;
                if (start) begin
                    busy <= 1'b1;
                    e    <= 4'd0;
                    cnt  <= 12'd0;
                    if (cpha) begin
                        tx_sh <= wf_dout;
                    end else begin
                        tx_sh  <= wf_dout << 1;
                        mosi_o <= wf_dout[7];
                    end
                end
            end else if (cnt == hm1) begin
                cnt   <= 12'd0;
                sck_r <= ~sck_r;
                e     <= e + 4'd1;
                if (sample_now) rx_sh <= {rx_sh[6:0], miso_i};
                if (out_now) begin
                    mosi_o <= tx_sh[7];
                    tx_sh  <= tx_sh << 1;
                end
                if (e == 4'd15) begin
                    busy <= 1'b0;
                    if (blk == icnt) begin
                        blk  <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        blk <= blk + 2'd1;
                    end
                end
            end else begin
                cnt <= cnt + 12'd1;
            end
        end
    end

endmodule
