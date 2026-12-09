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
  logic [7:0] spcr_r;     // bit1:0 SPR, bit2 CPHA, bit3 CPOL, bit4 MSTR(=1), bit5 reserved, bit6 SPE, bit7 SPIE
  logic [7:0] sper_r;     // bit1:0 ESPR, bit5:2 reserved, bit7:6 ICNT
  logic       spif_r, wcol_r;
  logic       ack_r;
  logic [7:0] dat_r;
  logic       sck_r, mosi_r;
  logic       busy_r;

  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wrp, wwp, rrp, rwp;
  logic [2:0] wcnt, rcnt;

  logic [3:0]  eidx;
  logic [11:0] hcnt;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  blk;

  // ---------------- combinational decode ----------------
  logic       spe, cpha, cpol, spie;
  logic [1:0] icnt;
  logic [3:0] rate;
  logic [3:0] kval;
  logic [11:0] hmax;
  logic       acc, wfull, wempty, rfull, rempty;
  logic       start, tick, tend, is_samp, is_chg;
  logic       wpush, wattempt, rpush, rpop, clr_spif, clr_wcol;
  logic [7:0] rmux, rx_full;

  always_comb begin
    spe   = spcr_r[6];
    cpha  = spcr_r[2];
    cpol  = spcr_r[3];
    spie  = spcr_r[7];
    icnt  = sper_r[7:6];
    rate  = {sper_r[1:0], spcr_r[1:0]};

    case (rate)
      4'b0000: kval = 4'd0;
      4'b0001: kval = 4'd1;
      4'b0010: kval = 4'd2;
      4'b0011: kval = 4'd4;
      4'b0100: kval = 4'd5;
      4'b0101: kval = 4'd3;
      4'b0110: kval = 4'd6;
      4'b0111: kval = 4'd7;
      4'b1000: kval = 4'd8;
      4'b1001: kval = 4'd9;
      4'b1010: kval = 4'd10;
      default: kval = 4'd11;
    endcase
    hmax = (12'd1 << kval) - 12'd1;

    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    acc = cyc_i & stb_i & ~ack_r;

    start = ~busy_r & spe & ~wempty;
    tick  = busy_r & (hcnt == hmax);
    tend  = tick & (eidx == 4'd15);

    // half-period edge index decode
    is_samp = cpha ? eidx[0] : ~eidx[0];
    is_chg  = cpha ? (~eidx[0] & (eidx != 4'd0)) : eidx[0];

    rx_full = cpha ? {rxsh[6:0], miso_i} : rxsh;

    wpush     = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wattempt  = acc & we_i & (adr_i == 2'd2) & spe &  wfull;
    rpush     = tend & ~rfull;
    rpop      = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    clr_spif  = acc & we_i & (adr_i == 2'd1) & dat_i[7];
    clr_wcol  = acc & we_i & (adr_i == 2'd1) & dat_i[6];

    case (adr_i)
      2'd0:    rmux = spcr_r;
      2'd1:    rmux = {spif_r, wcol_r, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rmux = rmem[rrp];
      default: rmux = sper_r;
    endcase
  end

  always_comb begin
    ack_o  = ack_r;
    dat_o  = dat_r;
    sck_o  = sck_r;
    mosi_o = mosi_r;
    inta_o = spif_r & spie;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_r  <= 8'h10;
      sper_r  <= 8'h00;
      spif_r  <= 1'b0;
      wcol_r  <= 1'b0;
      ack_r   <= 1'b0;
      dat_r   <= 8'h00;
      sck_r   <= 1'b0;
      mosi_r  <= 1'b0;
      busy_r  <= 1'b0;
      wrp     <= 2'd0;
      wwp     <= 2'd0;
      wcnt    <= 3'd0;
      rrp     <= 2'd0;
      rwp     <= 2'd0;
      rcnt    <= 3'd0;
      eidx    <= 4'd0;
      hcnt    <= 12'd0;
      txsh    <= 8'h00;
      rxsh    <= 8'h00;
      blk     <= 2'd0;
    end else begin
      ack_r <= acc;

      // ----- bus register writes and reads -----
      if (acc) begin
        dat_r <= rmux;
        if (we_i) begin
          case (adr_i)
            2'd0: spcr_r <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            2'd3: sper_r <= dat_i;
            default: ;
          endcase
        end
      end

      // ----- flags -----
      spif_r <= spif_r & ~clr_spif;
      wcol_r <= wcol_r & ~clr_wcol;
      if (wattempt) wcol_r <= 1'b1;
      if (tend && (blk == icnt)) spif_r <= 1'b1;

      // ----- block counter -----
      if (tend) begin
        if (blk == icnt) blk <= 2'd0;
        else             blk <= blk + 2'd1;
      end

      // ----- write FIFO -----
      if (wpush) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (start) wrp <= wrp + 2'd1;
      wcnt <= wcnt + {2'b00, wpush} - {2'b00, start};

      // ----- read FIFO -----
      if (rpush) begin
        rmem[rwp] <= rx_full;
        rwp <= rwp + 2'd1;
      end
      if (rpop) rrp <= rrp + 2'd1;
      rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

      // ----- transfer engine -----
      if (!spe) begin
        busy_r <= 1'b0;
        sck_r  <= 1'b0;
        wrp    <= 2'd0;
        wwp    <= 2'd0;
        wcnt   <= 3'd0;
        rrp    <= 2'd0;
        rwp    <= 2'd0;
        rcnt   <= 3'd0;
        spif_r <= 1'b0;
        wcol_r <= 1'b0;
        blk    <= 2'd0;
        eidx   <= 4'd0;
        hcnt   <= 12'd0;
      end else if (start) begin
        busy_r <= 1'b1;
        hcnt   <= 12'd0;
        eidx   <= 4'd0;
        txsh   <= wmem[wrp];
        mosi_r <= wmem[wrp][7];
      end else if (busy_r) begin
        if (tick) begin
          hcnt <= 12'd0;
          sck_r <= ~sck_r;
          eidx  <= eidx + 4'd1;
          if (is_chg) begin
            txsh   <= txsh << 1;
            mosi_r <= txsh[6];
          end
          if (is_samp) rxsh <= {rxsh[6:0], miso_i};
          if (tend) busy_r <= 1'b0;
        end else begin
          hcnt <= hcnt + 12'd1;
        end
      end else begin
        sck_r <= cpol;
      end
    end
  end

endmodule
