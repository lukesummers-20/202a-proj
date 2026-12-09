module spi_fifo4 (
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
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    always_comb begin
        dout  = mem[rp];
        empty = (cnt == 3'd0);
        full  = (cnt == 3'd4);
        do_push = push & ~full;
        do_pop  = pop  & ~empty;
    end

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
    logic [7:0] spcr_q;
    logic [7:0] sper_q;
    logic       spif;
    logic       wcol;
    logic       busy;
    logic [10:0] hcnt;
    logic [3:0] edge_idx;
    logic [1:0] xcnt;
    logic [7:0] tx_sh;
    logic [7:0] rx_sh;
    logic       sck_q;
    logic       mosi_q;

    logic       acc;
    logic       spe_eff;
    logic       spe, cpol, cpha;
    logic [1:0] icnt;
    logic [3:0] rate;
    logic [10:0] half_m1;
    logic       tick;
    logic       start;
    logic [7:0] wf_dout, rf_dout;
    logic       wf_empty, wf_full, rf_empty, rf_full;
    logic       wpush, rf_push, rf_pop;
    logic [7:0] rx_full;
    logic [7:0] read_val;
    logic       leading;

    always_comb begin
        acc     = cyc_i & stb_i & ~ack_o;
        spe_eff = (acc & we_i & (adr_i == 2'd0)) ? dat_i[6] : spcr_q[6];
        spe     = spcr_q[6];
        cpol    = spcr_q[3];
        cpha    = spcr_q[2];
        icnt    = sper_q[7:6];
        rate    = {sper_q[1:0], spcr_q[1:0]};
        leading = ~edge_idx[0];
        tick    = busy & (hcnt == half_m1);
        start   = spe_eff & ~busy & ~wf_empty;
        wpush   = acc & we_i & (adr_i == 2'd2) & spe_eff & ~wf_full;
        rf_pop  = acc & ~we_i & (adr_i == 2'd2);
        rf_push = busy & tick & (edge_idx == 4'd15);
        rx_full = cpha ? {rx_sh[6:0], miso_i} : rx_sh;
        inta_o  = spif & spcr_q[7];
    end

    always_comb begin
        case (rate)
            4'b0000: half_m1 = 11'd0;
            4'b0001: half_m1 = 11'd1;
            4'b0010: half_m1 = 11'd3;
            4'b0011: half_m1 = 11'd15;
            4'b0100: half_m1 = 11'd31;
            4'b0101: half_m1 = 11'd7;
            4'b0110: half_m1 = 11'd63;
            4'b0111: half_m1 = 11'd127;
            4'b1000: half_m1 = 11'd255;
            4'b1001: half_m1 = 11'd511;
            4'b1010: half_m1 = 11'd1023;
            default: half_m1 = 11'd2047;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0:    read_val = spcr_q;
            2'd1:    read_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    read_val = rf_dout;
            default: read_val = sper_q;
        endcase
    end

    spi_fifo4 u_wfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe_eff),
        .push  (wpush),
        .pop   (start),
        .din   (dat_i),
        .dout  (wf_dout),
        .empty (wf_empty),
        .full  (wf_full)
    );

    spi_fifo4 u_rfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe_eff),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rx_full),
        .dout  (rf_dout),
        .empty (rf_empty),
        .full  (rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q   <= 8'h10;
            sper_q   <= 8'h00;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            busy     <= 1'b0;
            hcnt     <= 11'd0;
            edge_idx <= 4'd0;
            xcnt     <= 2'd0;
            tx_sh    <= 8'd0;
            rx_sh    <= 8'd0;
            sck_q    <= 1'b0;
            mosi_q   <= 1'b0;
            ack_o    <= 1'b0;
            dat_o    <= 8'd0;
        end else begin
            ack_o <= acc;

            if (acc) dat_o <= read_val;

            // register writes
            if (acc & we_i & (adr_i == 2'd0)) spcr_q <= dat_i | 8'h10;
            if (acc & we_i & (adr_i == 2'd3)) sper_q <= dat_i;

            // SPSR write clears flags
            if (acc & we_i & (adr_i == 2'd1)) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end

            // SPDR write while full: collision
            if (acc & we_i & (adr_i == 2'd2) & spe_eff & wf_full) wcol <= 1'b1;

            if (!spe_eff) begin
                busy   <= 1'b0;
                sck_q  <= 1'b0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                xcnt   <= 2'd0;
                edge_idx <= 4'd0;
            end else if (!busy) begin
                sck_q <= cpol;
                if (start) begin
                    busy     <= 1'b1;
                    hcnt     <= 11'd0;
                    edge_idx <= 4'd0;
                    tx_sh    <= wf_dout;
                    mosi_q   <= wf_dout[7];
                end
            end else begin
                if (tick) begin
                    hcnt     <= 11'd0;
                    sck_q    <= ~sck_q;
                    edge_idx <= edge_idx + 4'd1;
                    if (!cpha) begin
                        if (leading) begin
                            rx_sh <= {rx_sh[6:0], miso_i};
                        end else begin
                            tx_sh  <= tx_sh << 1;
                            mosi_q <= tx_sh[6];
                        end
                    end else begin
                        if (leading) begin
                            mosi_q <= tx_sh[7];
                            tx_sh  <= tx_sh << 1;
                        end else begin
                            rx_sh <= {rx_sh[6:0], miso_i};
                        end
                    end
                    if (edge_idx == 4'd15) begin
                        busy <= 1'b0;
                        if (xcnt == icnt) begin
                            spif <= 1'b1;
                            xcnt <= 2'd0;
                        end else begin
                            xcnt <= xcnt + 2'd1;
                        end
                    end
                end else begin
                    hcnt <= hcnt + 11'd1;
                end
            end
        end
    end

    assign sck_o  = sck_q;
    assign mosi_o = mosi_q;

endmodule
