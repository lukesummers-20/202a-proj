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

  logic        spe, cpol, cpha;
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [3:0]  rate;
  logic [11:0] hm1;

  logic [7:0]  wmem [0:3];
  logic [1:0]  wwp, wrp;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [0:3];
  logic [1:0]  rwp, rrp;
  logic [2:0]  rcnt;

  logic        busy;
  logic [11:0] cnt;
  logic [3:0]  k;
  logic [7:0]  txb, rxb;
  logic [1:0]  bcnt;

  logic        acc, wr_acc, rd_acc;
  logic        wempty, wfull, rempty, rfull;
  logic        start, xfer_done, push_w, push_r, pop_r;
  logic        leading;
  logic [2:0]  p;
  logic [7:0]  rx_full;

  assign spe     = spcr[6];
  assign cpol    = spcr[3];
  assign cpha    = spcr[2];
  assign rate    = {sper[1:0], spcr[1:0]};
  assign acc     = cyc_i & stb_i & ~ack_o;
  assign wr_acc  = acc & we_i;
  assign rd_acc  = acc & ~we_i;
  assign wempty  = (wcnt == 3'd0);
  assign wfull   = (wcnt == 3'd4);
  assign rempty  = (rcnt == 3'd0);
  assign rfull   = (rcnt == 3'd4);
  assign start   = spe & ~busy & ~wempty;
  assign leading = ~k[0];
  assign p       = k[3:1];
  assign rx_full = {rxb[6:0], miso_i};
  assign xfer_done = busy & (cnt == hm1) & k[0] & (p == 3'd7);
  assign push_w  = wr_acc & (adr_i == 2'd2) & ~wfull & spe;
  assign push_r  = xfer_done & ~rfull;
  assign pop_r   = rd_acc & (adr_i == 2'd2) & ~rempty;

  assign inta_o  = spif & spcr[7];

  always_comb begin
    case (rate)
      4'b0000: hm1 = 12'd0;
      4'b0001: hm1 = 12'd1;
      4'b0010: hm1 = 12'd3;
      4'b0011: hm1 = 12'd15;
      4'b0100: hm1 = 12'd31;
      4'b0101: hm1 = 12'd7;
      4'b0110: hm1 = 12'd63;
      4'b0111: hm1 = 12'd127;
      4'b1000: hm1 = 12'd255;
      4'b1001: hm1 = 12'd511;
      4'b1010: hm1 = 12'd1023;
      4'b1011: hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr  <= 8'h10;
      sper  <= 8'h00;
      spif  <= 1'b0;
      wcol  <= 1'b0;
      ack_o <= 1'b0;
      dat_o <= 8'h00;
      sck_o <= 1'b0;
      mosi_o <= 1'b0;
      wcnt  <= 3'd0;
      wwp   <= 2'd0;
      wrp   <= 2'd0;
      rcnt  <= 3'd0;
      rwp   <= 2'd0;
      rrp   <= 2'd0;
      busy  <= 1'b0;
      cnt   <= 12'd0;
      k     <= 4'd0;
      txb   <= 8'd0;
      rxb   <= 8'd0;
      bcnt  <= 2'd0;
    end else begin
      ack_o <= acc;

      // register writes
      if (wr_acc) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd2: begin
            if (wfull && spe) wcol <= 1'b1;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      // register reads
      if (rd_acc) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o <= rmem[rrp];
          2'd3: dat_o <= sper;
          default: dat_o <= 8'h00;
        endcase
      end

      if (!spe) begin
        // disabled: flush everything
        busy  <= 1'b0;
        sck_o <= 1'b0;
        cnt   <= 12'd0;
        k     <= 4'd0;
        bcnt  <= 2'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        wcnt  <= 3'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        rcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
      end else begin
        // write FIFO
        if (push_w) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (start) wrp <= wrp + 2'd1;
        if (push_w && !start)      wcnt <= wcnt + 3'd1;
        else if (start && !push_w) wcnt <= wcnt - 3'd1;

        // read FIFO
        if (push_r) begin
          rmem[rwp] <= rx_full;
          rwp <= rwp + 2'd1;
        end
        if (pop_r) rrp <= rrp + 2'd1;
        if (push_r && !pop_r)      rcnt <= rcnt + 3'd1;
        else if (pop_r && !push_r) rcnt <= rcnt - 3'd1;

        // transfer completion counting (SPIF)
        if (xfer_done) begin
          if (bcnt == sper[7:6]) begin
            bcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end

        // SPI engine
        if (!busy) begin
          sck_o <= cpol;
          if (start) begin
            busy  <= 1'b1;
            cnt   <= 12'd0;
            k     <= 4'd0;
            txb   <= wmem[wrp];
            mosi_o <= wmem[wrp][7];
          end
        end else if (cnt == hm1) begin
          cnt   <= 12'd0;
          k     <= k + 4'd1;
          sck_o <= ~sck_o;
          if (leading) begin
            if (cpha) mosi_o <= txb[3'd7 - p];
          end else begin
            rxb <= rx_full;
            if (!cpha && p != 3'd7) mosi_o <= txb[3'd6 - p];
            if (k == 4'd15) busy <= 1'b0;
          end
        end else begin
          cnt <= cnt + 12'd1;
        end
      end
    end
  end

endmodule
