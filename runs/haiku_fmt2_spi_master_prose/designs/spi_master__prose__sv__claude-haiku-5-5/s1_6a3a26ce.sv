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

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wrp, wwp, rrp, rwp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [3:0]  eidx;
  logic [11:0] hcnt;
  logic [7:0]  tx_sh;
  logic [7:0]  rx_sh;
  logic [1:0]  bcnt;

  logic        spe;
  logic        cpol;
  logic        cpha;
  logic [3:0]  rate;
  logic [11:0] hval;
  logic [11:0] hm1;

  logic        accept;
  logic        wfull, wempty, rfull, rempty;
  logic        wr_spdr, rd_spdr;
  logic        start;
  logic        tick;
  logic        byte_done;
  logic        push_w, pop_w;
  logic        push_r, pop_r;

  assign spe   = spcr[6];
  assign cpol  = spcr[3];
  assign cpha  = spcr[2];
  assign rate  = {sper[1:0], spcr[1:0]};

  always_comb begin
    case (rate)
      4'b0000: hval = 12'd1;
      4'b0001: hval = 12'd2;
      4'b0010: hval = 12'd4;
      4'b0011: hval = 12'd16;
      4'b0100: hval = 12'd32;
      4'b0101: hval = 12'd8;
      4'b0110: hval = 12'd64;
      4'b0111: hval = 12'd128;
      4'b1000: hval = 12'd256;
      4'b1001: hval = 12'd512;
      4'b1010: hval = 12'd1024;
      4'b1011: hval = 12'd2048;
      default: hval = 12'd1;
    endcase
  end

  assign hm1       = hval - 12'd1;
  assign accept    = cyc_i & stb_i & ~ack_o;
  assign wfull     = (wcnt == 3'd4);
  assign wempty    = (wcnt == 3'd0);
  assign rfull     = (rcnt == 3'd4);
  assign rempty    = (rcnt == 3'd0);
  assign wr_spdr   = accept &  we_i & (adr_i == 2'd2);
  assign rd_spdr   = accept & ~we_i & (adr_i == 2'd2);
  assign start     = ~busy & ~wempty;
  assign tick      = busy & (hcnt == hm1);
  assign byte_done = tick & (eidx == 4'd15);
  assign push_w    = wr_spdr & ~wfull;
  assign pop_w     = start;
  assign push_r    = byte_done & ~rfull;
  assign pop_r     = rd_spdr & ~rempty;

  always_comb begin
    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      wrp    <= 2'd0;
      wwp    <= 2'd0;
      rrp    <= 2'd0;
      rwp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      eidx   <= 4'd0;
      hcnt   <= 12'd0;
      tx_sh  <= 8'h00;
      rx_sh  <= 8'h00;
      bcnt   <= 2'd0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
    end else begin
      ack_o <= accept;

      // Bus read data
      if (accept && !we_i) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o <= rmem[rrp];
          2'd3: dat_o <= sper;
        endcase
      end

      // Bus register writes
      if (accept && we_i) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      // Core disabled: clear everything
      if (!spe) begin
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        busy  <= 1'b0;
        eidx  <= 4'd0;
        hcnt  <= 12'd0;
        bcnt  <= 2'd0;
        sck_o <= 1'b0;
      end else begin
        // Write FIFO
        if (push_w) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (pop_w) begin
          wrp <= wrp + 2'd1;
        end
        if (push_w && !pop_w)      wcnt <= wcnt + 3'd1;
        else if (pop_w && !push_w) wcnt <= wcnt - 3'd1;

        // WCOL on write to full FIFO
        if (wr_spdr && wfull) wcol <= 1'b1;

        // Read FIFO
        if (push_r) begin
          rmem[rwp] <= {rx_sh[6:0], miso_i};
          rwp <= rwp + 2'd1;
        end
        if (pop_r) begin
          rrp <= rrp + 2'd1;
        end
        if (push_r && !pop_r)      rcnt <= rcnt + 3'd1;
        else if (pop_r && !push_r) rcnt <= rcnt - 3'd1;

        // Transfer engine
        if (!busy) begin
          sck_o <= cpol;
          if (start) begin
            busy  <= 1'b1;
            eidx  <= 4'd0;
            hcnt  <= 12'd0;
            mosi_o <= wmem[wrp][7];
            tx_sh <= cpha ? wmem[wrp] : {wmem[wrp][6:0], 1'b0};
          end
        end else begin
          if (hcnt == hm1) begin
            hcnt  <= 12'd0;
            eidx  <= eidx + 4'd1;
            sck_o <= ~sck_o;
            if (eidx[0]) rx_sh <= {rx_sh[6:0], miso_i};
            if ((eidx[0] ^ cpha) == 1'b1) begin
              mosi_o <= tx_sh[7];
              tx_sh  <= {tx_sh[6:0], 1'b0};
            end
            if (byte_done) begin
              busy <= 1'b0;
              if (bcnt == sper[7:6]) begin
                bcnt <= 2'd0;
                spif <= 1'b1;
              end else begin
                bcnt <= bcnt + 2'd1;
              end
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end
      end
    end
  end

endmodule
