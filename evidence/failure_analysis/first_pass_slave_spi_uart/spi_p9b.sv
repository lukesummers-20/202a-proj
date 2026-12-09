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

    // Registers
    logic [7:0] spcr;
    logic [7:0] sper;
    logic       spif;
    logic       wcol;

    // Write FIFO
    logic [7:0] wmem [4];
    logic [1:0] wwp;
    logic [1:0] wrp;
    logic [2:0] wcnt;

    // Read FIFO
    logic [7:0] rmem [4];
    logic [1:0] rwp;
    logic [1:0] rrp;
    logic [2:0] rcnt;

    // Core state
    logic        busy;
    logic [3:0]  e;
    logic [11:0] hc;
    logic [11:0] hm1;
    logic        sck;
    logic [7:0]  txs;
    logic [7:0]  rx;
    logic [1:0]  bcnt;

    // Decoded control
    logic       spe;
    logic       cpol;
    logic       cpha;
    logic [1:0] icnt;

    // Combinational control
    logic       acc;
    logic       wr_spdr;
    logic       rd_spdr;
    logic       push_w;
    logic       pop_w;
    logic       push_r;
    logic       pop_r;
    logic       byte_end;
    logic       hc_end;
    logic       wcol_set;
    logic [2:0] wcnt_n;
    logic [2:0] rcnt_n;
    logic [7:0] rd_val;

    always_comb begin
        spe  = spcr[6];
        cpol = spcr[3];
        cpha = spcr[2];
        icnt = sper[7:6];

        case ({sper[1:0], spcr[1:0]})
            4'b0000: hm1 = 12'd0;     // period 2
            4'b0001: hm1 = 12'd1;     // period 4
            4'b0010: hm1 = 12'd3;     // period 8
            4'b0011: hm1 = 12'd15;    // period 32
            4'b0100: hm1 = 12'd31;    // period 64
            4'b0101: hm1 = 12'd7;     // period 16
            4'b0110: hm1 = 12'd63;    // period 128
            4'b0111: hm1 = 12'd127;   // period 256
            4'b1000: hm1 = 12'd255;   // period 512
            4'b1001: hm1 = 12'd511;   // period 1024
            4'b1010: hm1 = 12'd1023;  // period 2048
            4'b1011: hm1 = 12'd2047;  // period 4096
            default: hm1 = 12'd0;
        endcase

        acc      = cyc_i & stb_i & ~ack_o;
        wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
        rd_spdr  = acc & ~we_i & (adr_i == 2'd2);
        hc_end   = (hc == hm1);
        byte_end = busy & hc_end & (e == 4'd15);

        push_w   = wr_spdr & (wcnt != 3'd4);
        wcol_set = wr_spdr & (wcnt == 3'd4);
        pop_w    = spe & (wcnt != 3'd0) & (~busy | byte_end);
        push_r   = spe & byte_end;
        pop_r    = rd_spdr & (rcnt != 3'd0);

        wcnt_n = wcnt + {2'b00, push_w} - {2'b00, pop_w};
        rcnt_n = rcnt + {2'b00, push_r} - {2'b00, pop_r};

        case (adr_i)
            2'd0:    rd_val = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rd_val = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                               (rcnt == 3'd4), (rcnt == 3'd0)};
            2'd2:    rd_val = rmem[rrp];
            default: rd_val = sper;
        endcase
    end

    always_comb begin
        mosi_o = txs[7];
        inta_o = spif & spcr[7];
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr <= 8'h10;
            sper <= 8'h00;
            spif <= 1'b0;
            wcol <= 1'b0;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            sck   <= 1'b0;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            wcnt  <= 3'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            rcnt  <= 3'd0;
            busy  <= 1'b0;
            e     <= 4'd0;
            hc    <= 12'd0;
            txs   <= 8'd0;
            rx    <= 8'd0;
            bcnt  <= 2'd0;
        end else begin
            ack_o <= acc;
            if (acc && !we_i)
                dat_o <= rd_val;

            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr <= dat_i;
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe) begin
                spif  <= 1'b0;
                wcol  <= 1'b0;
                busy  <= 1'b0;
                sck   <= 1'b0;
                hc    <= 12'd0;
                e     <= 4'd0;
                bcnt  <= 2'd0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                wcnt  <= 3'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                rcnt  <= 3'd0;
            end else begin
                // Status flag clears from bus (core set below takes priority)
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wcol_set)
                    wcol <= 1'b1;

                // Write FIFO
                if (push_w) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (pop_w)
                    wrp <= wrp + 2'd1;
                wcnt <= wcnt_n;

                // Read FIFO
                if (push_r) begin
                    rmem[rwp] <= {rx[6:0], miso_i};
                    rwp <= rwp + 2'd1;
                end
                if (pop_r)
                    rrp <= rrp + 2'd1;
                rcnt <= rcnt_n;

                // SPI core
                if (!busy) begin
                    sck <= cpol;
                    if (pop_w) begin
                        busy <= 1'b1;
                        txs  <= wmem[wrp];
                        hc   <= 12'd0;
                        e    <= 4'd0;
                    end
                end else if (hc_end) begin
                    hc  <= 12'd0;
                    sck <= ~sck;
                    e   <= e + 4'd1;
                    if (!e[0]) begin
                        // leading edge
                        if (cpha && (e != 4'd0))
                            txs <= txs << 1;
                    end else begin
                        // trailing edge: sample miso
                        rx <= {rx[6:0], miso_i};
                        if (!cpha)
                            txs <= txs << 1;
                        if (e == 4'd15) begin
                            if (bcnt == icnt) begin
                                bcnt <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                bcnt <= bcnt + 2'd1;
                            end
                            if (pop_w) begin
                                txs <= wmem[wrp];
                                e   <= 4'd0;
                            end else begin
                                busy <= 1'b0;
                            end
                        end
                    end
                end else begin
                    hc <= hc + 12'd1;
                end
            end
        end
    end

assign sck_o = sck;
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
