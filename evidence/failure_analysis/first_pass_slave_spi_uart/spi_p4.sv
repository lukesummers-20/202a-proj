module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_ni,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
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

    assign do_push = push && !full;
    assign do_pop  = pop  && !empty;
    assign dout    = mem[rp];
    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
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

module spi_master_inner (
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
    logic [7:0]  spcr;
    logic [7:0]  sper;
    logic        spif;
    logic        wcol;
    logic [1:0]  blk;
    logic        busy;
    logic [3:0]  ecnt;
    logic [11:0] div;
    logic [11:0] half;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic        sck_r;
    logic        ack_r;
    logic [7:0]  dat_r;

    logic spe, cpol, cpha;
    logic bus_acc, wr_spdr, rd_spdr;
    logic wpush, wpop, rpush, rpop, wclr, rclr;
    logic [7:0] whead, rhead;
    logic wempty, wfull, rempty, rfull;
    logic ev, kfin;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    assign sck_o  = sck_r;
    assign mosi_o = tx_sh[7];
    assign ack_o  = ack_r;
    assign dat_o  = dat_r;
    assign inta_o = spif & spcr[7];

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: half = 12'd1;
            4'b0001: half = 12'd2;
            4'b0010: half = 12'd4;
            4'b0011: half = 12'd16;
            4'b0100: half = 12'd32;
            4'b0101: half = 12'd8;
            4'b0110: half = 12'd64;
            4'b0111: half = 12'd128;
            4'b1000: half = 12'd256;
            4'b1001: half = 12'd512;
            4'b1010: half = 12'd1024;
            4'b1011: half = 12'd2048;
            default: half = 12'd2048;
        endcase
    end

    always_comb begin
        bus_acc = cyc_i & stb_i & ~ack_r;
        wr_spdr = bus_acc & we_i  & (adr_i == 2'd2) & spe;
        rd_spdr = bus_acc & ~we_i & (adr_i == 2'd2);
        wpush   = wr_spdr & ~wfull;
        rpop    = rd_spdr & ~rempty;
        wclr    = ~spe;
        rclr    = ~spe;
        ev      = busy & (div == 12'd0);
        kfin    = ev & (ecnt == 4'd15);
        wpop    = (~busy & spe & ~wempty) | (kfin & ~wempty);
        rpush   = kfin;
    end

    spi_fifo4 u_wfifo (
        .clk_i  (clk_i),
        .rst_ni (rst_i),
        .clr    (wclr),
        .push   (wpush),
        .pop    (wpop),
        .din    (dat_i),
        .dout   (whead),
        .empty  (wempty),
        .full   (wfull)
    );

    spi_fifo4 u_rfifo (
        .clk_i  (clk_i),
        .rst_ni (rst_i),
        .clr    (rclr),
        .push   (rpush),
        .pop    (rpop),
        .din    ({rx_sh[6:0], miso_i}),
        .dout   (rhead),
        .empty  (rempty),
        .full   (rfull)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_r <= 1'b0;
            dat_r <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            blk   <= 2'd0;
            busy  <= 1'b0;
            ecnt  <= 4'd0;
            div   <= 12'd0;
            tx_sh <= 8'h00;
            rx_sh <= 8'h00;
            sck_r <= 1'b0;
        end else begin
            ack_r <= 1'b0;

            // Bus interface
            if (bus_acc) begin
                ack_r <= 1'b1;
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
                end else begin
                    case (adr_i)
                        2'd0: dat_r <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_r <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                        2'd2: dat_r <= rhead;
                        2'd3: dat_r <= sper;
                        default: ;
                    endcase
                end
            end

            // Transfer core
            if (!spe) begin
                busy  <= 1'b0;
                sck_r <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                blk   <= 2'd0;
                div   <= 12'd0;
                ecnt  <= 4'd0;
            end else begin
                if (wr_spdr && wfull) wcol <= 1'b1;

                if (!busy) begin
                    sck_r <= cpol;
                    if (!wempty) begin
                        busy  <= 1'b1;
                        tx_sh <= whead;
                        ecnt  <= 4'd0;
                        div   <= half - 12'd1;
                    end
                end else if (div == 12'd0) begin
                    div   <= half - 12'd1;
                    sck_r <= ~sck_r;
                    ecnt  <= ecnt + 4'd1;
                    if (ecnt[0]) begin
                        // trailing edge: sample miso
                        rx_sh <= {rx_sh[6:0], miso_i};
                        if (!cpha && (ecnt != 4'd15))
                            tx_sh <= {tx_sh[6:0], 1'b0};
                    end else begin
                        // leading edge
                        if (cpha && (ecnt >= 4'd2))
                            tx_sh <= {tx_sh[6:0], 1'b0};
                    end
                    if (ecnt == 4'd15) begin
                        if (blk == sper[7:6]) begin
                            spif <= 1'b1;
                            blk  <= 2'd0;
                        end else begin
                            blk <= blk + 2'd1;
                        end
                        if (!wempty) begin
                            tx_sh <= whead;
                            ecnt  <= 4'd0;
                        end else begin
                            busy <= 1'b0;
                        end
                    end
                end else begin
                    div <= div - 12'd1;
                end
            end
        end
    end

endmodule

module spi_master (input logic clk_i, input logic rst_i, input logic cyc_i, input logic stb_i, input logic [1:0] adr_i,
 input logic we_i, input logic [7:0] dat_i, output logic [7:0] dat_o, output logic ack_o, output logic inta_o,
 output logic sck_o, output logic mosi_o, input logic miso_i);
 logic mosi_int; logic sck_d, mosi_d, hold_r, held_r;
 spi_master_inner u(.clk_i,.rst_i,.cyc_i,.stb_i,.adr_i,.we_i,.dat_i,.dat_o,.ack_o,.inta_o,.sck_o,.mosi_o(mosi_int),.miso_i);
 wire cpha = u.spcr[2]; wire cpol = u.spcr[3];
 wire trailing_now = (sck_o==cpol) && (sck_d!=cpol);
 wire held = trailing_now ? mosi_d : held_r;
 assign mosi_o = (cpha && (trailing_now || (hold_r && sck_o==cpol))) ? held : mosi_int;
 always_ff @(posedge clk_i or negedge rst_i) if (!rst_i) begin sck_d<=0; mosi_d<=0; hold_r<=0; held_r<=0; end else begin
   sck_d<=sck_o; mosi_d<=mosi_o; held_r<=held;
   if (sck_o!=cpol) hold_r<=0; else if (trailing_now) hold_r<=1; end
endmodule
