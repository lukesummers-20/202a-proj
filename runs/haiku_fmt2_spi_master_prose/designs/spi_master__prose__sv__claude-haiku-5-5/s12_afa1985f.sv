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
  logic [1:0]  wrd, wwr;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [0:3];
  logic [1:0]  rrd, rwr;
  logic [2:0]  rcnt;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic        busy, run;
  logic [11:0] cnt;
  logic [3:0]  ebit;
  logic [7:0]  txsh, rxsh;
  logic        sck_q, mosi_q;
  logic [1:0]  bcnt;
  logic        inta_q;

  // ---------------- decoded signals ----------------
  logic        spe, cpol, cpha;
  logic        wfull, wempty, rfull, rempty;
  logic [3:0]  code;
  logic [11:0] hp;
  logic [7:0]  rdata;
  logic        acc, wr_spdr, wcol_set, rd_spdr, load, toggle, complete;

  assign spe    = spcr[6];
  assign cpol   = spcr[3];
  assign cpha   = spcr[2];
  assign code   = {sper[1:0], spcr[1:0]};
  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  always_comb begin
    case (code)
      4'd0:    hp = 12'd1;
      4'd1:    hp = 12'd2;
      4'd2:    hp = 12'd4;
      4'd3:    hp = 12'd16;
      4'd4:    hp = 12'd32;
      4'd5:    hp = 12'd8;
      4'd6:    hp = 12'd64;
      4'd7:    hp = 12'd128;
      4'd8:    hp = 12'd256;
      4'd9:    hp = 12'd512;
      4'd10:   hp = 12'd1024;
      4'd11:   hp = 12'd2048;
      default: hp = 12'd1;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0:    rdata = spcr;
      2'd1:    rdata = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rdata = rempty ? 8'h00 : rmem[rrd];
      default: rdata = sper;
    endcase
  end

  assign acc       = cyc_i && stb_i && !ack_q;
  assign wr_spdr   = acc && we_i && (adr_i == 2'd2) && spe && !wfull;
  assign wcol_set  = acc && we_i && (adr_i == 2'd2) && spe && wfull;
  assign rd_spdr   = acc && !we_i && (adr_i == 2'd2) && !rempty;
  assign load      = spe && !busy && !wempty;
  assign toggle    = run && (cnt == 12'd0);
  assign complete  = toggle && (ebit == 4'd15);

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wrd     <= 2'd0;
      wwr     <= 2'd0;
      wcnt    <= 3'd0;
      rrd     <= 2'd0;
      rwr     <= 2'd0;
      rcnt    <= 3'd0;
      ack_q   <= 1'b0;
      dat_q   <= 8'h00;
      busy    <= 1'b0;
      run     <= 1'b0;
      cnt     <= 12'd0;
      ebit    <= 4'd0;
      txsh    <= 8'h00;
      rxsh    <= 8'h00;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
      bcnt    <= 2'd0;
      inta_q  <= 1'b0;
    end else begin
      // bus interface
      ack_q  <= acc;
      inta_q <= spif && spcr[7];

      if (acc) begin
        dat_q <= rdata;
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
        end
      end

      if (!spe) begin
        // disabled: flush everything
        busy  <= 1'b0;
        run   <= 1'b0;
        cnt   <= 12'd0;
        ebit  <= 4'd0;
        bcnt  <= 2'd0;
        sck_q <= 1'b0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        wrd   <= 2'd0;
        wwr   <= 2'd0;
        wcnt  <= 3'd0;
        rrd   <= 2'd0;
        rwr   <= 2'd0;
        rcnt  <= 3'd0;
      end else begin
        // ---- write FIFO ----
        if (wr_spdr) begin
          wmem[wwr] <= dat_i;
          wwr       <= wwr + 2'd1;
        end
        if (load) begin
          txsh   <= wmem[wrd];
          wrd    <= wrd + 2'd1;
          busy   <= 1'b1;
          if (!cpha) mosi_q <= wmem[wrd][7];
        end
        if (wr_spdr && !load)
          wcnt <= wcnt + 3'd1;
        else if (load && !wr_spdr)
          wcnt <= wcnt - 3'd1;

        if (wcol_set) wcol <= 1'b1;

        // ---- SCK generation and bit engine ----
        if (!run)
          sck_q <= cpol;
        else if (toggle)
          sck_q <= ~sck_q;

        if (!run) begin
          if (cnt != 12'd0)
            cnt <= cnt - 12'd1;
          else if (busy) begin
            run  <= 1'b1;
            cnt  <= hp - 12'd1;
            ebit <= 4'd0;
          end
        end else begin
          if (cnt != 12'd0) begin
            cnt <= cnt - 12'd1;
          end else begin
            cnt  <= hp - 12'd1;
            ebit <= ebit + 4'd1;
            if (!ebit[0]) begin
              // leading edge
              if (cpha) begin
                mosi_q <= txsh[7];
                txsh   <= txsh << 1;
              end
            end else begin
              // trailing edge: sample miso
              rxsh <= {rxsh[6:0], miso_i};
              if (!cpha && (ebit != 4'd15)) begin
                txsh   <= txsh << 1;
                mosi_q <= txsh[6];
              end
              if (ebit == 4'd15) begin
                run  <= 1'b0;
                busy <= 1'b0;
              end
            end
          end
        end

        // ---- read FIFO and SPIF ----
        if (complete) begin
          rmem[rwr] <= {rxsh[6:0], miso_i};
          rwr       <= rwr + 2'd1;
          if (bcnt == sper[7:6]) begin
            spif <= 1'b1;
            bcnt <= 2'd0;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end

        if (rd_spdr) rrd <= rrd + 2'd1;

        if (complete && !rd_spdr)
          rcnt <= rcnt + 3'd1;
        else if (rd_spdr && !complete)
          rcnt <= rcnt - 3'd1;
      end
    end
  end

endmodule
