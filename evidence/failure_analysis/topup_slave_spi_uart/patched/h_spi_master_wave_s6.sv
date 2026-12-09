module spi_fifo4 (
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
    logic [7:0] mem [4];
    logic [1:0] wp_q, rp_q;
    logic [2:0] cnt_q;
    logic       do_push, do_pop;

    assign empty_o = (cnt_q == 3'd0);
    assign full_o  = (cnt_q == 3'd4);
    assign do_push = push_i & ~full_o;
    assign do_pop  = pop_i & ~empty_o;
    assign dout_o  = mem[rp_q];

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp_q] <= din_i;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp_q  <= 2'd0;
            rp_q  <= 2'd0;
            cnt_q <= 3'd0;
        end else if (clr_i) begin
            wp_q  <= 2'd0;
            rp_q  <= 2'd0;
            cnt_q <= 3'd0;
        end else begin
            if (do_push) wp_q <= wp_q + 2'd1;
            if (do_pop)  rp_q <= rp_q + 2'd1;
            if (do_push & ~do_pop)      cnt_q <= cnt_q + 3'd1;
            else if (do_pop & ~do_push) cnt_q <= cnt_q - 3'd1;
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

    function automatic logic [10:0] half_max(input logic [3:0] r);
        case (r)
            4'd0:    half_max = 11'd0;
            4'd1:    half_max = 11'd1;
            4'd2:    half_max = 11'd3;
            4'd3:    half_max = 11'd15;
            4'd4:    half_max = 11'd31;
            4'd5:    half_max = 11'd7;
            4'd6:    half_max = 11'd63;
            4'd7:    half_max = 11'd127;
            4'd8:    half_max = 11'd255;
            4'd9:    half_max = 11'd511;
            4'd10:   half_max = 11'd1023;
            4'd11:   half_max = 11'd2047;
            default: half_max = 11'd0;
        endcase
    endfunction

    // Registers
    logic [1:0] spr_q, espr_q, icnt_q; logic [3:0] rsv_e_q;
    logic       cpha_q, cpol_q, rsv_q, spe_q, spie_q;
    logic       spif_q, wcol_q;
    logic       busy_q, sck_q, mosi_q, ack_q, inta_q;
    logic [7:0] tx_q, rx_q, dat_q;
    logic [3:0] ecnt_q;
    logic [10:0] hcnt_q;
    logic [1:0] blk_q;

    // FIFO signals
    logic       wfull, wempty, rffull, rfempty;
    logic [7:0] wdout, rdout;

    // Control
    logic       take, bus_wr, bus_rd, start, samp, tick, done;
    logic [3:0] rate;
    logic [10:0] hmax;
    logic [7:0] rx_final;

    assign take    = cyc_i & stb_i & ~ack_q;
    assign bus_wr  = take & we_i & (adr_i == 2'd2);
    assign bus_rd  = take & ~we_i & (adr_i == 2'd2);
    assign rate    = {espr_q, spr_q};
    assign hmax    = half_max(rate);
    assign start   = spe_q & ~busy_q & ~wempty;
    assign samp    = cpha_q ? ecnt_q[0] : ~ecnt_q[0];
    assign tick    = busy_q & (hcnt_q == hmax);
    assign done    = tick & (ecnt_q == 4'd15);
    assign rx_final = samp ? {rx_q[6:0], miso_i} : rx_q;

    spi_fifo4 u_wfifo (
        .clk_i   (clk_i),
        .rst_i   (rst_i),
        .clr_i   (~spe_q),
        .push_i  (bus_wr & spe_q),
        .din_i   (dat_i),
        .pop_i   (start),
        .dout_o  (wdout),
        .empty_o (wempty),
        .full_o  (wfull)
    );

    spi_fifo4 u_rfifo (
        .clk_i   (clk_i),
        .rst_i   (rst_i),
        .clr_i   (~spe_q),
        .push_i  (done & spe_q),
        .din_i   (rx_final),
        .pop_i   (bus_rd),
        .dout_o  (rdout),
        .empty_o (rfempty),
        .full_o  (rffull)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spr_q   <= 2'd0;
            espr_q  <= 2'd0;
            icnt_q  <= 2'd0; rsv_e_q <= 4'd0;
            cpha_q  <= 1'b0;
            cpol_q  <= 1'b0;
            rsv_q   <= 1'b0;
            spe_q   <= 1'b0;
            spie_q  <= 1'b0;
            spif_q  <= 1'b0;
            wcol_q  <= 1'b0;
            busy_q  <= 1'b0;
            sck_q   <= 1'b0;
            mosi_q  <= 1'b0;
            ack_q   <= 1'b0;
            inta_q  <= 1'b0;
            tx_q    <= 8'd0;
            rx_q    <= 8'd0;
            dat_q   <= 8'd0;
            ecnt_q  <= 4'd0;
            hcnt_q  <= 11'd0;
            blk_q   <= 2'd0;
        end else begin
            ack_q  <= cyc_i & stb_i & ~ack_q;
            inta_q <= spif_q & spie_q;

            // Bus access
            if (take) begin
                if (!we_i) begin
                    case (adr_i)
                        2'd0: dat_q <= {spie_q, spe_q, rsv_q, 1'b1, cpol_q, cpha_q, spr_q};
                        2'd1: dat_q <= {spif_q, wcol_q, 2'b00, wfull, wempty, rffull, rfempty};
                        2'd2: dat_q <= rfempty ? 8'h00 : rdout;
                        2'd3: dat_q <= {icnt_q, rsv_e_q, espr_q};
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: begin
                            spr_q  <= dat_i[1:0];
                            cpha_q <= dat_i[2];
                            cpol_q <= dat_i[3];
                            rsv_q  <= dat_i[5];
                            spe_q  <= dat_i[6];
                            spie_q <= dat_i[7];
                        end
                        2'd1: begin
                            if (dat_i[7]) spif_q <= 1'b0;
                            if (dat_i[6]) wcol_q <= 1'b0;
                        end
                        2'd3: begin
                            espr_q <= dat_i[1:0];
                            icnt_q <= dat_i[7:6]; rsv_e_q <= dat_i[5:2];
                        end
                        default: ;
                    endcase
                end
            end

            // Core engine (later assignments take priority)
            if (!spe_q) begin
                busy_q <= 1'b0;
                sck_q  <= 1'b0;
                ecnt_q <= 4'd0;
                hcnt_q <= 11'd0;
                blk_q  <= 2'd0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
            end else begin
                if (bus_wr & wfull) wcol_q <= 1'b1;

                if (!busy_q) begin
                    sck_q <= cpol_q;
                    if (start) begin
                        busy_q <= 1'b1;
                        tx_q   <= wdout;
                        ecnt_q <= 4'd0;
                        hcnt_q <= 11'd0;
                        if (!cpha_q) mosi_q <= wdout[7];
                    end
                end else if (tick) begin
                    hcnt_q <= 11'd0;
                    sck_q  <= ~sck_q;
                    ecnt_q <= ecnt_q + 4'd1;
                    if (samp) rx_q <= {rx_q[6:0], miso_i};
                    if (!samp) begin
                        mosi_q <= cpha_q ? tx_q[7] : tx_q[6];
                        tx_q   <= {tx_q[6:0], 1'b0};
                    end
                    if (ecnt_q == 4'd15) begin
                        busy_q <= 1'b0;
                        if (blk_q == icnt_q) begin
                            spif_q <= 1'b1;
                            blk_q  <= 2'd0;
                        end else begin
                            blk_q <= blk_q + 2'd1;
                        end
                    end
                end else begin
                    hcnt_q <= hcnt_q + 11'd1;
                end
            end
        end
    end

    assign dat_o  = dat_q;
    assign ack_o  = ack_q;
    assign inta_o = inta_q;
    assign sck_o  = sck_q;
    assign mosi_o = mosi_q;

endmodule
