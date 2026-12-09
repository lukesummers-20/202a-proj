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

  // ---------------- state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [1:0]  tcnt;
  logic [7:0]  wmem [4];
  logic [1:0]  wwp, wrp;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [4];
  logic [1:0]  rwp, rrp;
  logic [2:0]  rcnt;
  logic        busy;
  logic [3:0]  eidx;
  logic [11:0] cnt;
  logic        sck_r, mosi_r;
  logic [7:0]  tx, rx;
  logic        ack_r;
  logic [7:0]  dat_r;

  // ---------------- combinational helpers ----------------
  logic        acc, wr_acc, rd_acc;
  logic [7:0]  spcr_n, sper_n;
  logic        spe_n;
  logic [3:0]  rate;
  logic [11:0] half;
  logic [7:0]  rd_val;
  logic        spe, cpol, cpha;
  logic        wfull, wempty, rfull, rempty;
  logic        wpush, wcol_set, wpop, rpush, rpop;
  logic [2:0]  wcnt_n, rcnt_n;
  logic [7:0]  rx_final;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];

  assign acc    = cyc_i & stb_i & ~ack_r;
  assign wr_acc = acc & we_i;
  assign rd_acc = acc & ~we_i;

  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  assign rate = {sper[1:0], spcr[1:0]};

  always_comb begin
    spcr_n = spcr;
    sper_n = sper;
    if (wr_acc && adr_i == 2'd0) spcr_n = {dat_i[7:5], 1'b1, dat_i[3:0]};
    if (wr_acc && adr_i == 2'd3) sper_n = dat_i;
    spe_n = spcr_n[6];
  end

  always_comb begin
    case (rate)
      4'd0:    half = 12'd1;
      4'd1:    half = 12'd2;
      4'd2:    half = 12'd4;
      4'd3:    half = 12'd16;
      4'd4:    half = 12'd32;
      4'd5:    half = 12'd8;
      4'd6:    half = 12'd64;
      4'd7:    half = 12'd128;
      4'd8:    half = 12'd256;
      4'd9:    half = 12'd512;
      4'd10:   half = 12'd1024;
      4'd11:   half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0: rd_val = spcr;
      2'd1: rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2: rd_val = rempty ? 8'h00 : rmem[rrp];
      default: rd_val = sper;
    endcase
  end

  // SPDR write / read pointers
  assign wpush    = wr_acc & (adr_i == 2'd2) & spe & ~wfull;
  assign wcol_set = wr_acc & (adr_i == 2'd2) & spe & wfull;
  assign rpop     = rd_acc & (adr_i == 2'd2) & ~rempty;

  // core events
  assign wpop = spe & ((~busy & ~wempty) |
                       (busy & (cnt == 12'd1) & (eidx == 4'd15) & ~wempty));
  assign rpush = spe & busy & (cnt == 12'd1) & (eidx == 4'd15);
  assign rx_final = cpha ? {rx[6:0], miso_i} : rx;

  always_comb begin
    wcnt_n = wcnt + (wpush ? 3'd1 : 3'd0) - (wpop ? 3'd1 : 3'd0);
    rcnt_n = rcnt + (rpush ? 3'd1 : 3'd0) - (rpop ? 3'd1 : 3'd0);
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr  <= 8'h10;
      sper  <= 8'h00;
      spif  <= 1'b0;
      wcol  <= 1'b0;
      tcnt  <= 2'd0;
      wwp   <= 2'd0;
      wrp   <= 2'd0;
      wcnt  <= 3'd0;
      rwp   <= 2'd0;
      rrp   <= 2'd0;
      rcnt  <= 3'd0;
      busy  <= 1'b0;
      eidx  <= 4'd0;
      cnt   <= 12'd0;
      sck_r <= 1'b0;
      mosi_r <= 1'b0;
      tx    <= 8'h00;
      rx    <= 8'h00;
      ack_r <= 1'b0;
      dat_r <= 8'h00;
    end else begin
      ack_r <= acc;
      if (acc) dat_r <= rd_val;
      spcr <= spcr_n;
      sper <= sper_n;

      if (!spe_n) begin
        // core disabled: clear everything
        spif  <= 1'b0;
        wcol  <= 1'b0;
        tcnt  <= 2'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        wcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        rcnt  <= 3'd0;
        busy  <= 1'b0;
        eidx  <= 4'd0;
        cnt   <= 12'd0;
        sck_r <= 1'b0;
      end else begin
        // SPSR flag clears
        if (wr_acc && adr_i == 2'd1) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcol_set) wcol <= 1'b1;

        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        wcnt <= wcnt_n;

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_final;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        rcnt <= rcnt_n;

        // block counting / SPIF (set after clear so set wins)
        if (rpush) begin
          if (tcnt == sper[7:6]) begin
            tcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            tcnt <= tcnt + 2'd1;
          end
        end

        // transfer engine
        if (!busy) begin
          sck_r <= cpol;
          if (wpop) begin
            busy   <= 1'b1;
            eidx   <= 4'd0;
            cnt    <= half;
            tx     <= wmem[wrp];
            mosi_r <= wmem[wrp][7];
          end
        end else begin
          if (cnt == 12'd1) begin
            cnt   <= half;
            sck_r <= ~sck_r;
            eidx  <= eidx + 4'd1;
            if (!eidx[0]) begin
              // leading edge
              if (!cpha) rx <= {rx[6:0], miso_i};
              else       mosi_r <= tx[7];
            end else begin
              // trailing edge
              if (cpha) rx <= {rx[6:0], miso_i};
              tx <= tx << 1;
              if (!cpha) mosi_r <= tx[6];
            end
            if (eidx == 4'd15) begin
              if (wpop) begin
                eidx   <= 4'd0;
                tx     <= wmem[wrp];
                mosi_r <= wmem[wrp][7];
              end else begin
                busy <= 1'b0;
              end
            end
          end else begin
            cnt <= cnt - 12'd1;
          end
        end
      end
    end
  end

  // ---------------- outputs ----------------
  assign ack_o  = ack_r;
  assign dat_o  = dat_r;
  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;
  assign inta_o = spif & spcr[7];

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
