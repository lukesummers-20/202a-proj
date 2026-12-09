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
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign do_push = push & ~full;
    assign do_pop  = pop  & ~empty;

    always_ff @(posedge clk) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (flush) begin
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

    assign dout  = mem[rp];
    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);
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
    logic [7:0]  spcr_r;
    logic [7:0]  sper_r;
    logic        spif_r;
    logic        wcol_r;
    logic        ack_r;
    logic        busy;
    logic        sck_r;
    logic        mosi_r;
    logic [7:0]  dat_o_r;
    logic [7:0]  tx_sr;
    logic [7:0]  rx_sr;
    logic [11:0] hcnt;
    logic [2:0]  bitcnt;
    logic [1:0]  blk;

    logic spe;
    logic cpol;
    logic cpha;
    logic acc;
    logic [3:0]  rate_code;
    logic [11:0] hm1;
    logic tick;
    logic trailing;
    logic done;

    logic        wf_push;
    logic        wf_pop;
    logic        wf_full;
    logic        wf_empty;
    logic [7:0]  wf_dout;
    logic        rf_push;
    logic        rf_pop;
    logic        rf_full;
    logic        rf_empty;
    logic [7:0]  rf_dout;
    logic [7:0]  rf_din;

    assign spe  = spcr_r[6];
    assign cpol = spcr_r[3];
    assign cpha = spcr_r[2];
    assign acc  = cyc_i & stb_i & ~ack_r;

    assign rate_code = {sper_r[1:0], spcr_r[1:0]};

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

    assign tick     = busy & (hcnt == hm1);
    assign trailing = (sck_r != cpol);
    assign done     = tick & trailing & (bitcnt == 3'd7);

    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    assign wf_pop  = ~busy & spe & ~wf_empty;
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2);
    assign rf_push = done;
    assign rf_din  = {rx_sr[6:0], miso_i};

    spi_fifo u_wf (
        .clk   (clk_i),
        .rst_n (rst_i),
        .flush (~spe),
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
        .flush (~spe),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rf_din),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    assign ack_o  = ack_r;
    assign dat_o  = dat_o_r;
    assign inta_o = spif_r & spcr_r[7];
    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_r  <= 8'h10;
            sper_r  <= 8'h00;
            spif_r  <= 1'b0;
            wcol_r  <= 1'b0;
            ack_r   <= 1'b0;
            busy    <= 1'b0;
            sck_r   <= 1'b0;
            mosi_r  <= 1'b0;
            dat_o_r <= 8'h00;
            tx_sr   <= 8'h00;
            rx_sr   <= 8'h00;
            hcnt    <= 12'd0;
            bitcnt  <= 3'd0;
            blk     <= 2'd0;
        end else begin
            ack_r <= acc;

            // Register reads
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_o_r <= spcr_r;
                    2'd1: dat_o_r <= {spif_r, wcol_r, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                    2'd2: dat_o_r <= rf_dout;
                    2'd3: dat_o_r <= sper_r;
                    default: dat_o_r <= 8'h00;
                endcase
            end

            // Register writes
            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr_r <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif_r <= 1'b0;
                        if (dat_i[6]) wcol_r <= 1'b0;
                    end
                    2'd2: begin
                        if (spe && wf_full) wcol_r <= 1'b1;
                    end
                    2'd3: sper_r <= dat_i;
                    default: ;
                endcase
            end

            // Transfer engine
            if (!spe) begin
                busy   <= 1'b0;
                sck_r  <= 1'b0;
                hcnt   <= 12'd0;
                bitcnt <= 3'd0;
                blk    <= 2'd0;
                spif_r <= 1'b0;
                wcol_r <= 1'b0;
            end else if (!busy) begin
                sck_r <= cpol;
                hcnt  <= 12'd0;
                if (!wf_empty) begin
                    busy   <= 1'b1;
                    tx_sr  <= wf_dout;
                    mosi_r <= wf_dout[7];
                    bitcnt <= 3'd0;
                end
            end else if (tick) begin
                hcnt  <= 12'd0;
                sck_r <= ~sck_r;
                if (!trailing) begin
                    // leading edge
                    if (cpha) mosi_r <= tx_sr[7];
                end else begin
                    // trailing edge: sample miso, advance bit
                    rx_sr  <= {rx_sr[6:0], miso_i};
                    tx_sr  <= tx_sr << 1;
                    bitcnt <= bitcnt + 3'd1;
                    if (!cpha && (bitcnt != 3'd7)) mosi_r <= tx_sr[6];
                    if (bitcnt == 3'd7) begin
                        busy <= 1'b0;
                        if (blk == sper_r[7:6]) begin
                            blk    <= 2'd0;
                            spif_r <= 1'b1;
                        end else begin
                            blk <= blk + 2'd1;
                        end
                    end
                end
            end else begin
                hcnt <= hcnt + 12'd1;
            end
        end
    end

endmodule
