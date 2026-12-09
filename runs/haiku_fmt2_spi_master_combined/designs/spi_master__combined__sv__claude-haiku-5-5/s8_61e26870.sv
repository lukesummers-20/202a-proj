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
  logic [7:0]  spcr_nx, sper_nx;
  logic        spif, wcol;
  logic [7:0]  wf [0:3];
  logic [7:0]  rf [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [7:0]  txsh, rxsh;
  logic [3:0]  eidx;
  logic [11:0] hcnt, hmax;
  logic [1:0]  bcnt;

  logic acc, wr_spcr, wr_sper, wr_spsr, wr_spdr, rd_spdr;
  logic start, done, wpush, rpop, en;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_spcr  = acc & we_i & (adr_i == 2'd0);
  assign wr_spsr  = acc & we_i & (adr_i == 2'd1);
  assign wr_spdr  = acc & we_i & (adr_i == 2'd2);
  assign wr_sper  = acc & we_i & (adr_i == 2'd3);
  assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2);
  assign start    = ~busy & (wcnt != 3'd0);
  assign wpush    = wr_spdr & (wcnt != 3'd4);
  assign done     = busy & (eidx == 4'd15) & (hcnt == hmax);
  assign rpop     = rd_spdr & (rcnt != 3'd0);
  assign en       = spcr_nx[6];

  // Next-state values of the configuration registers
  always_comb begin
    spcr_nx = spcr;
    sper_nx = sper;
    if (wr_spcr) begin
      spcr_nx = dat_i;
      spcr_nx[4] = 1'b1;
    end
    if (wr_sper) sper_nx = dat_i;
  end

  // Half-period count (clk cycles minus one) from rate code {ESPR, SPR}
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'd0:    hmax = 12'd0;
      4'd1:    hmax = 12'd1;
      4'd2:    hmax = 12'd3;
      4'd3:    hmax = 12'd15;
      4'd4:    hmax = 12'd31;
      4'd5:    hmax = 12'd7;
      4'd6:    hmax = 12'd63;
      4'd7:    hmax = 12'd127;
      4'd8:    hmax = 12'd255;
      4'd9:    hmax = 12'd511;
      4'd10:   hmax = 12'd1023;
      4'd11:   hmax = 12'd2047;
      default: hmax = 12'd0;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      eidx   <= 4'd0;
      hcnt   <= 12'd0;
      bcnt   <= 2'd0;
    end else begin
      spcr   <= spcr_nx;
      sper   <= sper_nx;
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      // Bus read data (held while ack_o is 1)
      if (acc && !we_i) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                          (rcnt == 3'd4), (rcnt == 3'd0)};
          2'd2: dat_o <= rf[rrp];
          2'd3: dat_o <= sper;
        endcase
      end

      // Read FIFO bookkeeping (overridden by disable below if needed)
      rcnt <= rcnt + {2'b0, done} - {2'b0, rpop};
      rrp  <= rpop ? (rrp + 2'd1) : rrp;

      if (!en) begin
        // Disabled: flush everything, abandon transfer
        busy  <= 1'b0;
        sck_o <= 1'b0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        bcnt  <= 2'd0;
        eidx  <= 4'd0;
        hcnt  <= 12'd0;
      end else begin
        // SPSR flag clears
        if (wr_spsr) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end

        // SPDR write into write FIFO
        if (wr_spdr) begin
          if (wcnt == 3'd4) wcol <= 1'b1;
          else              wf[wwp] <= dat_i;
        end
        wwp  <= wwp + {1'b0, wpush};
        wcnt <= wcnt + {2'b0, wpush} - {2'b0, start};

        // Transfer engine
        if (!busy) begin
          sck_o <= spcr_nx[3];
          if (start) begin
            busy   <= 1'b1;
            txsh   <= wf[wrp];
            mosi_o <= wf[wrp][7];
            wrp    <= wrp + 2'd1;
            eidx   <= 4'd0;
            hcnt   <= 12'd0;
          end
        end else begin
          if (hcnt == hmax) begin
            hcnt  <= 12'd0;
            sck_o <= ~sck_o;
            eidx  <= eidx + 4'd1;
            if (!eidx[0]) begin
              // leading edge
              if (spcr[2]) mosi_o <= txsh[7];
            end else begin
              // trailing edge: sample miso, shift out next bit
              rxsh <= {rxsh[6:0], miso_i};
              txsh <= {txsh[6:0], 1'b0};
              if (!spcr[2]) mosi_o <= txsh[6];
              if (eidx == 4'd15) begin
                busy <= 1'b0;
                rf[rwp] <= {rxsh[6:0], miso_i};
                rwp <= rwp + 2'd1;
                if (bcnt == sper[7:6]) begin
                  bcnt <= 2'd0;
                  spif <= 1'b1;
                end else begin
                  bcnt <= bcnt + 2'd1;
                end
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
