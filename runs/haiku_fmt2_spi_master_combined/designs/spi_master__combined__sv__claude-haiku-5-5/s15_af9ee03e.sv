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

  // ---------------- state ----------------
  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q, ack_q, inta_q;
  logic [7:0]  dat_o_q;
  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wwr, wrd, rwr, rrd;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [11:0] hc;
  logic [3:0]  ec;
  logic [7:0]  tx_sh, rx_sh;
  logic [1:0]  bcnt;
  logic        sck_q, mosi_q;

  // ---------------- decode ----------------
  logic        spe, cpol, cpha;
  logic [3:0]  code;
  logic [11:0] hlim;

  assign spe  = spcr_q[6];
  assign cpol = spcr_q[3];
  assign cpha = spcr_q[2];
  assign code = {sper_q[1:0], spcr_q[1:0]};

  always_comb begin
    case (code)
      4'b0000: hlim = 12'd0;     // period 2
      4'b0001: hlim = 12'd1;     // period 4
      4'b0010: hlim = 12'd3;     // period 8
      4'b0011: hlim = 12'd15;    // period 32
      4'b0100: hlim = 12'd31;    // period 64
      4'b0101: hlim = 12'd7;     // period 16
      4'b0110: hlim = 12'd63;    // period 128
      4'b0111: hlim = 12'd127;   // period 256
      4'b1000: hlim = 12'd255;   // period 512
      4'b1001: hlim = 12'd511;   // period 1024
      4'b1010: hlim = 12'd1023;  // period 2048
      4'b1011: hlim = 12'd2047;  // period 4096
      default: hlim = 12'd0;
    endcase
  end

  logic acc, wr, rd_acc;
  logic wfull, wempty, rfull, rempty;
  logic wstart, wpush, rpush, rpop;
  logic xfer_edge, xfer_end;
  logic [7:0] rxbyte;

  assign acc      = cyc_i & stb_i & ~ack_q;
  assign wr       = acc & we_i;
  assign rd_acc   = acc & ~we_i;
  assign wfull    = (wcnt == 3'd4);
  assign wempty   = (wcnt == 3'd0);
  assign rfull    = (rcnt == 3'd4);
  assign rempty   = (rcnt == 3'd0);

  assign wstart    = spe & ~busy & ~wempty;
  assign wpush     = wr & (adr_i == 2'd2) & spe & ~wfull;
  assign rpop      = rd_acc & (adr_i == 2'd2) & ~rempty;

  assign xfer_edge = busy & (hc == hlim);
  assign xfer_end  = xfer_edge & (ec == 4'd15);
  assign rpush     = xfer_end & spe & ~rfull;
  assign rxbyte    = {rx_sh[6:0], miso_i};

  assign ack_o  = ack_q;
  assign inta_o = inta_q;
  assign dat_o  = dat_o_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      ack_q   <= 1'b0;
      inta_q  <= 1'b0;
      dat_o_q <= 8'h00;
      wwr     <= 2'd0;
      wrd     <= 2'd0;
      rwr     <= 2'd0;
      rrd     <= 2'd0;
      wcnt    <= 3'd0;
      rcnt    <= 3'd0;
      busy    <= 1'b0;
      hc      <= 12'd0;
      ec      <= 4'd0;
      tx_sh   <= 8'd0;
      rx_sh   <= 8'd0;
      bcnt    <= 2'd0;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
    end else begin
      // ---- bus interface ----
      ack_q  <= acc;
      inta_q <= spif_q & spcr_q[7];

      if (rd_acc) begin
        case (adr_i)
          2'd0: dat_o_q <= spcr_q;
          2'd1: dat_o_q <= {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o_q <= rmem[rrd];
          2'd3: dat_o_q <= sper_q;
        endcase
      end

      if (wr) begin
        case (adr_i)
          2'd0: spcr_q <= dat_i | 8'h10;
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: sper_q <= dat_i;
          default: ;
        endcase
      end

      // write collision
      if (wr && (adr_i == 2'd2) && spe && wfull)
        wcol_q <= 1'b1;

      // write FIFO push / pointers / count
      if (wpush) begin
        wmem[wwr] <= dat_i;
      end
      wwr  <= wwr + {1'b0, wpush};
      wrd  <= wrd + {1'b0, wstart};
      wcnt <= wcnt + {2'b00, wpush} - {2'b00, wstart};

      // read FIFO pop / push / pointers / count
      if (rpush) begin
        rmem[rwr] <= rxbyte;
      end
      rwr  <= rwr + {1'b0, rpush};
      rrd  <= rrd + {1'b0, rpop};
      rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

      // ---- transfer engine ----
      if (!busy) begin
        sck_q <= cpol;
        hc    <= 12'd0;
        ec    <= 4'd0;
        if (wstart) begin
          busy   <= 1'b1;
          tx_sh  <= cpha ? wmem[wrd] : {wmem[wrd][6:0], 1'b0};
          mosi_q <= wmem[wrd][7];
        end
      end else begin
        if (xfer_edge) begin
          hc    <= 12'd0;
          sck_q <= ~sck_q;
          ec    <= ec + 4'd1;
          // trailing edges (odd) sample miso
          if (ec[0]) rx_sh <= rxbyte;
          // CPHA=1: put bit on mosi at leading edge
          if (cpha && !ec[0]) begin
            mosi_q <= tx_sh[7];
            tx_sh  <= tx_sh << 1;
          end
          // CPHA=0: put next bit on mosi at trailing edge
          if (!cpha && ec[0] && (ec != 4'd15)) begin
            mosi_q <= tx_sh[7];
            tx_sh  <= tx_sh << 1;
          end
          if (ec == 4'd15) begin
            busy <= 1'b0;
          end
        end else begin
          hc <= hc + 12'd1;
        end
      end

      // SPIF block counter
      if (xfer_end) begin
        if (bcnt == sper_q[7:6]) begin
          spif_q <= 1'b1;
          bcnt   <= 2'd0;
        end else begin
          bcnt <= bcnt + 2'd1;
        end
      end

      // ---- disabled state overrides everything ----
      if (!spe) begin
        busy    <= 1'b0;
        sck_q   <= 1'b0;
        hc      <= 12'd0;
        ec      <= 4'd0;
        bcnt    <= 2'd0;
        spif_q  <= 1'b0;
        wcol_q  <= 1'b0;
        wwr     <= 2'd0;
        wrd     <= 2'd0;
        rwr     <= 2'd0;
        rrd     <= 2'd0;
        wcnt    <= 3'd0;
        rcnt    <= 3'd0;
      end
    end
  end

endmodule
