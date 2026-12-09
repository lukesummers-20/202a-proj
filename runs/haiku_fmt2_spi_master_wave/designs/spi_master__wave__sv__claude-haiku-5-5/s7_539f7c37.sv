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
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);
    assign dout    = mem[rp];
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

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
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop) begin
                rp <= rp + 2'd1;
            end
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
    logic [7:0]  spcr;     // reset 0x10
    logic [7:0]  sper;     // reset 0x00
    logic        spif;
    logic        wcol;
    logic        busy;
    logic [11:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic        sck_r;
    logic        mosi_r;
    logic [1:0]  bcnt;

    // ---------------- decoded config ----------------
    logic       spe, cpha, cpol;
    logic [3:0] rate;
    logic [1:0] icnt;
    logic [11:0] half_m1;

    assign spe   = spcr[6];
    assign cpha  = spcr[2];
    assign cpol  = spcr[3];
    assign rate  = {sper[1:0], spcr[1:0]};
    assign icnt  = sper[7:6];

    always_comb begin
        case (rate)
            4'd0:    half_m1 = 12'd0;
            4'd1:    half_m1 = 12'd1;
            4'd2:    half_m1 = 12'd3;
            4'd3:    half_m1 = 12'd15;
            4'd4:    half_m1 = 12'd31;
            4'd5:    half_m1 = 12'd7;
            4'd6:    half_m1 = 12'd63;
            4'd7:    half_m1 = 12'd127;
            4'd8:    half_m1 = 12'd255;
            4'd9:    half_m1 = 12'd511;
            4'd10:   half_m1 = 12'd1023;
            4'd11:   half_m1 = 12'd2047;
            default: half_m1 = 12'd2047;
        endcase
    end

    // ---------------- bus decode ----------------
    logic bus_acc, wr_spcr, wr_spsr, wr_spdr, rd_spdr, wr_sper;
    logic disable_c;

    assign bus_acc   = cyc_i & stb_i & ~ack_o;
    assign wr_spcr   = bus_acc & we_i  & (adr_i == 2'd0);
    assign wr_spsr   = bus_acc & we_i  & (adr_i == 2'd1);
    assign wr_spdr   = bus_acc & we_i  & (adr_i == 2'd2);
    assign wr_sper   = bus_acc & we_i  & (adr_i == 2'd3);
    assign rd_spdr   = bus_acc & ~we_i & (adr_i == 2'd2);
    assign disable_c = wr_spcr & ~dat_i[6];

    // ---------------- engine control ----------------
    logic tick, last_edge, out_edge, smp_edge, start;
    logic [7:0] rx_done;

    assign tick      = busy & (cnt == half_m1);
    assign last_edge = (ecnt == 4'd15);
    assign out_edge  = (cpha == 1'b0) ? ecnt[0] : ~ecnt[0];
    assign smp_edge  = (cpha == 1'b0) ? ~ecnt[0] : ecnt[0];
    assign start     = ~busy & spe & ~wempty & ~disable_c;
    assign rx_done   = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

    // ---------------- FIFOs ----------------
    logic [7:0] wdata, rdata;
    logic wfull, wempty, rfull, rempty;
    logic rpush;
    logic [7:0] spsr_rd;

    assign rpush   = tick & last_edge;
    assign spsr_rd = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    spi_fifo u_wfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (disable_c),
        .push  (wr_spdr & spe),
        .pop   (start),
        .din   (dat_i),
        .dout  (wdata),
        .empty (wempty),
        .full  (wfull)
    );

    spi_fifo u_rfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (disable_c),
        .push  (rpush),
        .pop   (rd_spdr & ~rempty),
        .din   (rx_done),
        .dout  (rdata),
        .empty (rempty),
        .full  (rfull)
    );

    // ---------------- outputs ----------------
    assign sck_o  = spe ? sck_r : 1'b0;
    assign mosi_o = mosi_r;
    assign inta_o = spif & spcr[7];

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            busy   <= 1'b0;
            cnt    <= 12'd0;
            ecnt   <= 4'd0;
            tx_sh  <= 8'd0;
            rx_sh  <= 8'd0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            bcnt   <= 2'd0;
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
        end else begin
            ack_o <= bus_acc;

            // register writes
            if (wr_spcr) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (wr_sper) sper <= dat_i;

            // register reads
            if (bus_acc & ~we_i) begin
                case (adr_i)
                    2'd0:    dat_o <= spcr;
                    2'd1:    dat_o <= spsr_rd;
                    2'd2:    dat_o <= rdata;
                    default: dat_o <= sper;
                endcase
            end

            // SPSR flag clears
            if (wr_spsr) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end

            // WCOL set on write to full FIFO
            if (wr_spdr & spe & wfull) wcol <= 1'b1;

            // block counting and SPIF set
            if (busy & tick & last_edge) begin
                if (bcnt == icnt) begin
                    bcnt <= 2'd0;
                    spif <= 1'b1;
                end else begin
                    bcnt <= bcnt + 2'd1;
                end
            end

            // transfer engine
            if (!busy) begin
                sck_r <= cpol;
                if (start) begin
                    busy <= 1'b1;
                    cnt  <= 12'd0;
                    ecnt <= 4'd0;
                    if (cpha) begin
                        tx_sh <= wdata;
                    end else begin
                        mosi_r <= wdata[7];
                        tx_sh  <= {wdata[6:0], 1'b0};
                    end
                end
            end else begin
                if (cnt == half_m1) begin
                    cnt   <= 12'd0;
                    sck_r <= ~sck_r;
                    ecnt  <= ecnt + 4'd1;
                    if (out_edge) begin
                        mosi_r <= tx_sh[7];
                        tx_sh  <= {tx_sh[6:0], 1'b0};
                    end
                    if (smp_edge) begin
                        rx_sh <= {rx_sh[6:0], miso_i};
                    end
                    if (last_edge) begin
                        busy <= 1'b0;
                    end
                end else begin
                    cnt <= cnt + 12'd1;
                end
            end

            // disable: abandon everything (highest priority)
            if (disable_c) begin
                spif  <= 1'b0;
                wcol  <= 1'b0;
                busy  <= 1'b0;
                cnt   <= 12'd0;
                ecnt  <= 4'd0;
                bcnt  <= 2'd0;
                sck_r <= cpol;
            end
        end
    end

endmodule
