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
  logic [7:0] spcr;
  logic [7:0] sper;
  logic       spif;
  logic       wcol;

  // ---------------- FIFOs ----------------
  logic [7:0] wmem [0:3];
  logic [1:0] wrp;
  logic [1:0] wrd;
  logic [2:0] wcnt;

  logic [7:0] rmem [0:3];
  logic [1:0] rrp;
  logic [1:0] rrd;
  logic [2:0] rcnt;

  // ---------------- transfer engine ----------------
  logic       active;
  logic [3:0] ecnt;
  logic [11:0] hcnt;
  logic [7:0] tx_sh;
  logic [7:0] rx_sh;
  logic [1:0] bcnt;

  // ---------------- derived signals ----------------
  logic       acc;
  logic       spe;
  logic       cpol;
  logic       cpha;
  logic [1:0] icnt;
  logic [11:0] hm1;
  logic       spe_n;
  logic       dis;
  logic       wpush;
  logic       wpop;
  logic       rpop;
  logic       done;
  logic [7:0] spsr_v;

  assign acc  = cyc_i & stb_i & ~ack_o;
  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign icnt = sper[7:6];

  always_comb begin
    case ({sper[1:0], spcr[1:0]})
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
      default: hm1 = 12'd2047;
    endcase
  end

  always_comb begin
    if (acc && we_i && (adr_i == 2'd0))
      spe_n = dat_i[6];
    else
      spe_n = spcr[6];
  end

  assign dis = ~spe_n;

  assign wpush = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
  assign wpop  = ~active & spe & (wcnt != 3'd0);
  assign rpop  = acc & ~we_i & (adr_i == 2'd2);
  assign done  = active & (hcnt == 12'd0) & (ecnt == 4'd15);

  assign spsr_v = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                   (rcnt == 3'd4), (rcnt == 3'd0)};

  always_comb begin
    inta_o = spif & spcr[7];
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      wcnt    <= 3'd0;
      wrp     <= 2'd0;
      wrd     <= 2'd0;
      rcnt    <= 3'd0;
      rrp     <= 2'd0;
      rrd     <= 2'd0;
      active  <= 1'b0;
      ecnt    <= 4'd0;
      hcnt    <= 12'd0;
      tx_sh   <= 8'h00;
      rx_sh   <= 8'h00;
      bcnt    <= 2'd0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
    end else begin
      ack_o <= acc;

      // ---------- bus register writes ----------
      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd2: begin
            if (spe && (wcnt == 3'd4)) wcol <= 1'b1;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      // ---------- bus register reads ----------
      if (acc && !we_i) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= spsr_v;
          2'd2: dat_o <= rmem[rrd];
          2'd3: dat_o <= sper;
          default: dat_o <= 8'h00;
        endcase
      end

      // ---------- disabled / enabled core ----------
      if (dis) begin
        spif   <= 1'b0;
        wcol   <= 1'b0;
        active <= 1'b0;
        sck_o  <= 1'b0;
        mosi_o <= 1'b0;
        bcnt   <= 2'd0;
        wcnt   <= 3'd0;
        wrp    <= 2'd0;
        wrd    <= 2'd0;
        rcnt   <= 3'd0;
        rrp    <= 2'd0;
        rrd    <= 2'd0;
        ecnt   <= 4'd0;
        hcnt   <= 12'd0;
        tx_sh  <= 8'h00;
        rx_sh  <= 8'h00;
      end else begin
        // write FIFO
        if (wpush) begin
          wmem[wrp] <= dat_i;
          wrp <= wrp + 2'd1;
        end
        if (wpush && !wpop)
          wcnt <= wcnt + 3'd1;
        else if (wpop && !wpush)
          wcnt <= wcnt - 3'd1;

        // read FIFO
        if (done) begin
          rmem[rrp] <= {rx_sh[6:0], miso_i};
          rrp <= rrp + 2'd1;
        end
        if (rpop)
          rrd <= rrd + 2'd1;
        if (done && !rpop)
          rcnt <= rcnt + 3'd1;
        else if (rpop && !done)
          rcnt <= rcnt - 3'd1;

        // transfer engine
        if (!active) begin
          sck_o <= cpol;
          if (wpop) begin
            active <= 1'b1;
            ecnt   <= 4'd0;
            hcnt   <= hm1;
            tx_sh  <= {wmem[wrd][6:0], 1'b0};
            mosi_o <= wmem[wrd][7];
            wrd    <= wrd + 2'd1;
          end
        end else if (hcnt == 12'd0) begin
          hcnt  <= hm1;
          sck_o <= ~sck_o;
          ecnt  <= ecnt + 4'd1;
          // sample miso on trailing edges (odd edge index)
          if (ecnt[0])
            rx_sh <= {rx_sh[6:0], miso_i};
          // shift mosi
          if (cpha == 1'b0) begin
            if (ecnt[0]) begin
              mosi_o <= tx_sh[7];
              tx_sh  <= {tx_sh[6:0], 1'b0};
            end
          end else begin
            if (!ecnt[0] && (ecnt != 4'd0)) begin
              mosi_o <= tx_sh[7];
              tx_sh  <= {tx_sh[6:0], 1'b0};
            end
          end
          // end of transfer
          if (ecnt == 4'd15) begin
            active <= 1'b0;
            if (bcnt == icnt) begin
              spif <= 1'b1;
              bcnt <= 2'd0;
            end else begin
              bcnt <= bcnt + 2'd1;
            end
          end
        end else begin
          hcnt <= hcnt - 12'd1;
        end
      end
    end
  end

endmodule
