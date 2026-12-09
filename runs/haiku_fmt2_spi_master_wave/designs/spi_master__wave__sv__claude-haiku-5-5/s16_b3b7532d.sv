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
  logic       spe, spie, cpol, cpha, rsv;
  logic [1:0] spr, espr, icnt;
  logic [3:0] res;
  logic       spif, wcol;

  // ---------------- FIFOs ----------------
  logic [7:0] wfifo [0:3];
  logic [7:0] rfifo [0:3];
  logic [1:0] wwr, wrd, rwr, rrd;
  logic [2:0] wcount, rcount;

  // ---------------- engine ----------------
  logic        busy;
  logic [11:0] cnt, hm1;
  logic [3:0]  k;
  logic [7:0]  tx_sr, rx_sr;
  logic        sck_r;
  logic [1:0]  bcnt;

  // ---------------- bus / control ----------------
  logic [7:0] rd_val;
  logic       acc, wr_acc, rd_acc;
  logic       wpush, wpop, rpush, rpop, wcol_set;

  assign acc    = cyc_i & stb_i & ~ack_o;
  assign wr_acc = acc & we_i;
  assign rd_acc = acc & ~we_i;

  assign wcol_set = wr_acc & (adr_i == 2'd2) & spe & (wcount == 3'd4);
  assign wpush    = wr_acc & (adr_i == 2'd2) & spe & (wcount != 3'd4);
  assign wpop     = ~busy & spe & (wcount != 3'd0);
  assign rpush    = busy & spe & (cnt == hm1) & (k == 4'd15);
  assign rpop     = rd_acc & (adr_i == 2'd2) & (rcount != 3'd0);

  assign sck_o  = sck_r & spe;
  assign inta_o = spif & spie;

  // half-period in clk cycles minus one, from rate code {ESPR, SPR}
  always_comb begin
    case ({espr, spr})
      4'd0:    hm1 = 12'd0;
      4'd1:    hm1 = 12'd1;
      4'd2:    hm1 = 12'd3;
      4'd3:    hm1 = 12'd15;
      4'd4:    hm1 = 12'd31;
      4'd5:    hm1 = 12'd7;
      4'd6:    hm1 = 12'd63;
      4'd7:    hm1 = 12'd127;
      4'd8:    hm1 = 12'd255;
      4'd9:    hm1 = 12'd511;
      4'd10:   hm1 = 12'd1023;
      4'd11:   hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  // read data multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = {spie, spe, rsv, 1'b1, cpol, cpha, spr};
      2'd1:    rd_val = {spif, wcol, 2'b00, (wcount == 3'd4), (wcount == 3'd0),
                         (rcount == 3'd4), (rcount == 3'd0)};
      2'd2:    rd_val = (rcount != 3'd0) ? rfifo[rrd] : 8'h00;
      2'd3:    rd_val = {icnt, res, espr};
      default: rd_val = 8'h00;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spe   <= 1'b0;
      spie  <= 1'b0;
      cpol  <= 1'b0;
      cpha  <= 1'b0;
      rsv   <= 1'b0;
      spr   <= 2'd0;
      espr  <= 2'd0;
      icnt  <= 2'd0;
      res   <= 4'd0;
      spif  <= 1'b0;
      wcol  <= 1'b0;
      wwr   <= 2'd0;
      wrd   <= 2'd0;
      rwr   <= 2'd0;
      rrd   <= 2'd0;
      wcount <= 3'd0;
      rcount <= 3'd0;
      busy  <= 1'b0;
      cnt   <= 12'd0;
      k     <= 4'd0;
      tx_sr <= 8'h00;
      rx_sr <= 8'h00;
      sck_r <= 1'b0;
      bcnt  <= 2'd0;
      mosi_o <= 1'b0;
      ack_o <= 1'b0;
      dat_o <= 8'h00;
    end else begin
      // ---------- bus interface ----------
      ack_o <= acc;
      if (acc) dat_o <= rd_val;

      if (wr_acc) begin
        case (adr_i)
          2'd0: begin
            spr  <= dat_i[1:0];
            cpha <= dat_i[2];
            cpol <= dat_i[3];
            rsv  <= dat_i[5];
            spe  <= dat_i[6];
            spie <= dat_i[7];
          end
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: begin
            espr <= dat_i[1:0];
            res  <= dat_i[5:2];
            icnt <= dat_i[7:6];
          end
          default: ;
        endcase
      end

      if (wcol_set) wcol <= 1'b1;

      // ---------- FIFO bookkeeping ----------
      if (!spe) begin
        wwr <= 2'd0; wrd <= 2'd0; rwr <= 2'd0; rrd <= 2'd0;
        wcount <= 3'd0; rcount <= 3'd0;
      end else begin
        if (wpush) begin
          wfifo[wwr] <= dat_i;
          wwr <= wwr + 2'd1;
        end
        if (wpop)  wrd <= wrd + 2'd1;
        if (rpush) rwr <= rwr + 2'd1;
        if (rpop)  rrd <= rrd + 2'd1;
        wcount <= wcount + {2'b00, wpush} - {2'b00, wpop};
        rcount <= rcount + {2'b00, rpush} - {2'b00, rpop};
      end

      // ---------- SPI engine ----------
      if (!spe) begin
        busy  <= 1'b0;
        cnt   <= 12'd0;
        k     <= 4'd0;
        bcnt  <= 2'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        sck_r <= cpol;
      end else if (!busy) begin
        sck_r <= cpol;
        if (wcount != 3'd0) begin
          busy <= 1'b1;
          cnt  <= 12'd0;
          k    <= 4'd0;
          if (cpha) begin
            tx_sr <= wfifo[wrd];
          end else begin
            mosi_o <= wfifo[wrd][7];
            tx_sr  <= {wfifo[wrd][6:0], 1'b0};
          end
        end
      end else if (cnt == hm1) begin
        cnt   <= 12'd0;
        k     <= k + 4'd1;
        sck_r <= ~sck_r;
        // sample miso on trailing edges (odd k)
        if (k[0]) rx_sr <= {rx_sr[6:0], miso_i};
        // drive mosi
        if (cpha == 1'b0) begin
          if (k[0] && (k != 4'd15)) begin
            mosi_o <= tx_sr[7];
            tx_sr  <= {tx_sr[6:0], 1'b0};
          end
        end else begin
          if (!k[0]) begin
            mosi_o <= tx_sr[7];
            tx_sr  <= {tx_sr[6:0], 1'b0};
          end
        end
        // transfer complete
        if (k == 4'd15) begin
          busy <= 1'b0;
          rfifo[rwr] <= {rx_sr[6:0], miso_i};
          if (bcnt == icnt) begin
            bcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end
      end else begin
        cnt <= cnt + 12'd1;
      end
    end
  end

endmodule
