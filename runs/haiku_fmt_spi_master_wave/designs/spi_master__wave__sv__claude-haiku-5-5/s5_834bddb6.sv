module spi_fifo (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic [7:0] din,
    input  logic       pop,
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

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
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
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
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
    logic [7:0]  spcr_q;     // reset 0x10
    logic [7:0]  sper_q;     // reset 0x00
    logic        spif_q;
    logic        wcol_q;
    logic        busy_q;
    logic        sck_q;
    logic        mosi_q;
    logic        ack_q;
    logic [7:0]  dat_q;
    logic [3:0]  tog_q;
    logic [11:0] cnt_q;
    logic [7:0]  tx_q;
    logic [7:0]  rx_q;
    logic [1:0]  blk_q;

    // ---------------- FIFO wires ----------------
    logic        wf_empty;
    logic        wf_full;
    logic [7:0]  wf_dout;
    logic        rf_empty;
    logic        rf_full;
    logic [7:0]  rf_dout;
    logic        wf_push;
    logic        wf_pop;
    logic        rf_push;
    logic        rf_pop;

    // ---------------- decode / control ----------------
    logic        spe;
    logic        cpol;
    logic        cpha;
    logic [1:0]  icnt;
    logic        accept;
    logic        bus_wr;
    logic [7:0]  rd_val;
    logic [11:0] half_m1;
    logic        start;
    logic        sample_now;
    logic        update_now;
    logic        ev;
    logic        finish;
    logic [7:0]  rx_final;

    assign spe    = spcr_q[6];
    assign cpol   = spcr_q[3];
    assign cpha   = spcr_q[2];
    assign icnt   = sper_q[7:6];

    assign accept = cyc_i & stb_i & ~ack_q;
    assign bus_wr = accept & we_i;

    assign ack_o  = ack_q;
    assign dat_o  = dat_q;
    assign sck_o  = sck_q;
    assign mosi_o = mosi_q;

    assign start      = ~busy_q & spe & ~wf_empty;
    assign sample_now = (tog_q[0] == cpha);
    assign update_now = (tog_q[0] != cpha);
    assign ev         = busy_q & (cnt_q == half_m1);
    assign finish     = ev & (tog_q == 4'd15);
    assign rx_final   = sample_now ? {rx_q[6:0], miso_i} : rx_q;

    assign wf_pop = start;
    assign rf_push = finish;
    assign wf_push = bus_wr & (adr_i == 2'd2) & spe;
    assign rf_pop  = accept & ~we_i & (adr_i == 2'd2);

    assign inta_o = spif_q & spcr_q[7];

    // half period minus one, from rate code {ESPR, SPR}
    always_comb begin
        case ({sper_q[1:0], spcr_q[1:0]})
            4'b0000: half_m1 = 12'd0;
            4'b0001: half_m1 = 12'd1;
            4'b0010: half_m1 = 12'd3;
            4'b0011: half_m1 = 12'd15;
            4'b0100: half_m1 = 12'd31;
            4'b0101: half_m1 = 12'd7;
            4'b0110: half_m1 = 12'd63;
            4'b0111: half_m1 = 12'd127;
            4'b1000: half_m1 = 12'd255;
            4'b1001: half_m1 = 12'd511;
            4'b1010: half_m1 = 12'd1023;
            4'b1011: half_m1 = 12'd2047;
            default: half_m1 = 12'd2047;
        endcase
    end

    // read data mux
    always_comb begin
        case (adr_i)
            2'd0:    rd_val = spcr_q;
            2'd1:    rd_val = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_val = rf_dout;
            default: rd_val = sper_q;
        endcase
    end

    spi_fifo u_wf (
        .clk   (clk_i),
        .rst_n (rst_i),
        .clr   (~spe),
        .push  (wf_push),
        .din   (dat_i),
        .pop   (wf_pop),
        .dout  (wf_dout),
        .empty (wf_empty),
        .full  (wf_full)
    );

    spi_fifo u_rf (
        .clk   (clk_i),
        .rst_n (rst_i),
        .clr   (~spe),
        .push  (rf_push),
        .din   (rx_final),
        .pop   (rf_pop),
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
            busy_q <= 1'b0;
            sck_q  <= 1'b0;
            mosi_q <= 1'b0;
            ack_q  <= 1'b0;
            dat_q  <= 8'h00;
            tog_q  <= 4'd0;
            cnt_q  <= 12'd0;
            tx_q   <= 8'h00;
            rx_q   <= 8'h00;
            blk_q  <= 2'd0;
        end else begin
            ack_q <= accept;
            if (accept) begin
                dat_q <= rd_val;
            end

            // bus writes
            if (bus_wr) begin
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
            if (bus_wr && (adr_i == 2'd2) && spe && wf_full) begin
                wcol_q <= 1'b1;
            end

            // transfer engine (later assignments take priority)
            if (!spe) begin
                busy_q <= 1'b0;
                cnt_q  <= 12'd0;
                tog_q  <= 4'd0;
                blk_q  <= 2'd0;
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
                sck_q  <= 1'b0;
            end else if (!busy_q) begin
                sck_q <= cpol;
                if (start) begin
                    busy_q <= 1'b1;
                    cnt_q  <= 12'd0;
                    tog_q  <= 4'd0;
                    tx_q   <= cpha ? wf_dout : {wf_dout[6:0], 1'b0};
                    if (!cpha) begin
                        mosi_q <= wf_dout[7];
                    end
                end
            end else if (cnt_q == half_m1) begin
                cnt_q <= 12'd0;
                sck_q <= ~sck_q;
                tog_q <= tog_q + 4'd1;
                rx_q  <= rx_final;
                if (update_now) begin
                    mosi_q <= tx_q[7];
                    tx_q   <= {tx_q[6:0], 1'b0};
                end
                if (finish) begin
                    busy_q <= 1'b0;
                    if (blk_q == icnt) begin
                        blk_q  <= 2'd0;
                        spif_q <= 1'b1;
                    end else begin
                        blk_q <= blk_q + 2'd1;
                    end
                end
            end else begin
                cnt_q <= cnt_q + 12'd1;
            end
        end
    end

endmodule
