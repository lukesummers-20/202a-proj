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
  logic [7:0]  wmem [4];
  logic [1:0]  wrp, wrd;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [4];
  logic [1:0]  rrp, rrd;
  logic [2:0]  rcnt;
  logic        busy, started;
  logic [3:0]  h;
  logic [11:0] cnt;
  logic [11:0] half;
  logic [7:0]  tx_sh, rx_sh;
  logic        sck_r;
  logic [1:0]  blk;
  logic [7:0]  rd_mux;

  logic spe, cpol, cpha;
  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];

  logic acc, wr_spdr, rd_spdr, wf_empty, wf_full, rf_empty, rf_full;
  logic start, xfer_end, push_wr, push_rx, pop_rd;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign wr_spdr   = acc & we_i & (adr_i == 2'd2);
  assign rd_spdr   = acc & ~we_i & (adr_i == 2'd2);
  assign wf_empty  = (wcnt == 3'd0);
  assign wf_full   = (wcnt == 3'd4);
  assign rf_empty  = (rcnt == 3'd0);
  assign rf_full   = (rcnt == 3'd4);
  assign start     = spe & ~busy & ~wf_empty;
  assign xfer_end  = spe & busy & started & (cnt == 12'd0) & (h == 4'd15);
  assign push_wr   = wr_spdr & spe & ~wf_full;
  assign pop_rd    = rd_spdr & ~rf_empty;
  assign push_rx   = xfer_end;
  assign sck_o     = sck_r & spe;

  // half period in clk cycles, from rate code {ESPR, SPR}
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
      default: half = 12'd1;
    endcase
  end

  // read multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_mux = spcr;
      2'd1:    rd_mux = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_mux = rmem[rrd];
      default: rd_mux = sper;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wrp     <= '0;
      wrd     <= '0;
      wcnt    <= '0;
      rrp     <= '0;
      rrd     <= '0;
      rcnt    <= '0;
      busy    <= 1'b0;
      started <= 1'b0;
      h       <= '0;
      cnt     <= '0;
      tx_sh   <= '0;
      rx_sh   <= '0;
      sck_r   <= 1'b0;
      mosi_o  <= 1'b0;
      blk     <= '0;
      ack_o   <= 1'b0;
      dat_o   <= '0;
      inta_o  <= 1'b0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      // bus register access
      if (acc) begin
        dat_o <= rd_mux;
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

      // FIFO handling
      if (wr_spdr && spe && wf_full) wcol <= 1'b1;
      if (push_wr) begin
        wmem[wrp] <= dat_i;
        wrp <= wrp + 2'd1;
      end
      if (push_rx) begin
        rmem[rrp] <= rx_sh;
        rrp <= rrp + 2'd1;
      end
      if (pop_rd) rrd <= rrd + 2'd1;
      wcnt <= wcnt + {2'b0, push_wr} - {2'b0, start};
      rcnt <= rcnt + {2'b0, push_rx} - {2'b0, pop_rd};

      // SPI core
      if (spe) begin
        if (start) begin
          busy    <= 1'b1;
          started <= 1'b0;
          h       <= 4'd0;
          cnt     <= 12'd0;
          wrd     <= wrd + 2'd1;
          if (cpha) begin
            tx_sh <= wmem[wrd];
          end else begin
            mosi_o <= wmem[wrd][7];
            tx_sh  <= {wmem[wrd][6:0], 1'b0};
          end
        end else if (busy) begin
          if (!started) begin
            // leading edge of pulse 0
            started <= 1'b1;
            sck_r   <= ~cpol;
            h       <= 4'd0;
            cnt     <= half - 12'd1;
            if (cpha) begin
              mosi_o <= tx_sh[7];
              tx_sh  <= {tx_sh[6:0], 1'b0};
            end
          end else if (cnt == 12'd0) begin
            if (h == 4'd15) begin
              // transfer complete
              busy  <= 1'b0;
              sck_r <= cpol;
            end else begin
              h     <= h + 4'd1;
              sck_r <= ~sck_r;
              cnt   <= half - 12'd1;
              // sample miso on edges producing a trailing edge (h even -> next odd)
              if (~h[0]) rx_sh <= {rx_sh[6:0], miso_i};
              // place mosi bit
              if (cpha ? h[0] : ~h[0]) begin
                mosi_o <= tx_sh[7];
                tx_sh  <= {tx_sh[6:0], 1'b0};
              end
            end
          end else begin
            cnt <= cnt - 12'd1;
          end
        end

        if (xfer_end) begin
          if (blk == sper[7:6]) begin
            blk  <= 2'd0;
            spif <= 1'b1;
          end else begin
            blk <= blk + 2'd1;
          end
        end
      end else begin
        // disabled: abandon everything
        busy    <= 1'b0;
        started <= 1'b0;
        sck_r   <= cpol;
        spif    <= 1'b0;
        wcol    <= 1'b0;
        blk     <= '0;
        wrp     <= '0;
        wrd     <= '0;
        wcnt    <= '0;
        rrp     <= '0;
        rrd     <= '0;
        rcnt    <= '0;
      end
    end
  end

endmodule
