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

  // ---------------- registers and state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [3:0]  ed;
  logic [7:0]  txb, rxsh;
  logic [11:0] hc, hm1;
  logic [1:0]  bc;

  // ---------------- derived signals ----------------
  logic        spe, cpol, cpha;
  logic        accept;
  logic        wfull, wempty, rfull, rempty;
  logic        last;
  logic        pop_req;
  logic        wr_spdr;
  logic        pop_r;
  logic [7:0]  rd_val;

  assign spe     = spcr[6];
  assign cpol    = spcr[3];
  assign cpha    = spcr[2];
  assign accept  = cyc_i & stb_i & ~ack_o;
  assign wfull   = (wcnt == 3'd4);
  assign wempty  = (wcnt == 3'd0);
  assign rfull   = (rcnt == 3'd4);
  assign rempty  = (rcnt == 3'd0);
  assign last    = busy & (hc == hm1) & (ed == 4'd15);
  assign pop_req = spe & (wcnt != 3'd0) & (~busy | last);
  assign wr_spdr = accept & we_i & (adr_i == 2'd2) & spe & ~wfull;
  assign pop_r   = accept & ~we_i & (adr_i == 2'd2);

  // half-period length minus one, from rate code {ESPR, SPR}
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
      default: hm1 = 12'd0;
    endcase
  end

  // read data multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr;
      2'd1:    rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_val = rmem[rrp];
      default: rd_val = sper;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      ed     <= 4'd0;
      txb    <= 8'h00;
      rxsh   <= 8'h00;
      hc     <= 12'd0;
      bc     <= 2'd0;
    end else begin
      inta_o <= spif & spcr[7];
      ack_o  <= accept;

      // ---------- bus register access ----------
      if (accept) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          dat_o <= rd_val;
        end
      end

      if (accept && we_i && (adr_i == 2'd2) && spe && wfull)
        wcol <= 1'b1;

      // ---------- write FIFO ----------
      if (wr_spdr) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (pop_req) begin
        txb <= wmem[wrp];
        wrp <= wrp + 2'd1;
      end
      if (wr_spdr && !pop_req)
        wcnt <= wcnt + 3'd1;
      else if (pop_req && !wr_spdr)
        wcnt <= wcnt - 3'd1;

      // ---------- read FIFO ----------
      if (last) begin
        rmem[rwp] <= {rxsh[6:0], miso_i};
        rwp <= rwp + 2'd1;
      end
      if (pop_r)
        rrp <= rrp + 2'd1;
      if (last && !pop_r)
        rcnt <= rcnt + 3'd1;
      else if (pop_r && !last)
        rcnt <= rcnt - 3'd1;

      // ---------- SPI engine ----------
      if (busy) begin
        if (hc == hm1) begin
          hc    <= 12'd0;
          sck_o <= ~sck_o;
          ed    <= ed + 4'd1;
          if (ed[0]) begin
            // trailing edge: sample miso, prepare next mosi bit for CPHA=0
            rxsh <= {rxsh[6:0], miso_i};
            if (!cpha && (ed != 4'd15))
              mosi_o <= txb[3'd6 - ed[3:1]];
          end else begin
            // leading edge: put bit on mosi for CPHA=1
            if (cpha)
              mosi_o <= txb[3'd7 - ed[3:1]];
          end
          if (last) begin
            if (bc == sper[7:6]) begin
              bc   <= 2'd0;
              spif <= 1'b1;
            end else begin
              bc <= bc + 2'd1;
            end
            if (pop_req) begin
              ed <= 4'd0;
              if (!cpha)
                mosi_o <= wmem[wrp][7];
            end else begin
              busy <= 1'b0;
            end
          end
        end else begin
          hc <= hc + 12'd1;
        end
      end else begin
        hc    <= 12'd0;
        sck_o <= cpol;
        if (pop_req) begin
          busy <= 1'b1;
          ed   <= 4'd0;
          if (!cpha)
            mosi_o <= wmem[wrp][7];
        end
      end

      // ---------- disabled state (highest priority, last) ----------
      if (!spcr[6]) begin
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        busy  <= 1'b0;
        sck_o <= 1'b0;
        hc    <= 12'd0;
        bc    <= 2'd0;
        ed    <= 4'd0;
      end
    end
  end

endmodule
