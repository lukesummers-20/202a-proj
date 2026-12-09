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

  // ------------------------------------------------------------------
  // Half-period (in clk_i cycles) from rate code {ESPR, SPR}
  // ------------------------------------------------------------------
  function automatic logic [10:0] half_cnt(input logic [3:0] code);
    case (code)
      4'b0000: half_cnt = 11'd1;     // period 2
      4'b0001: half_cnt = 11'd2;     // period 4
      4'b0010: half_cnt = 11'd4;     // period 8
      4'b0011: half_cnt = 11'd16;    // period 32
      4'b0100: half_cnt = 11'd32;    // period 64
      4'b0101: half_cnt = 11'd8;     // period 16
      4'b0110: half_cnt = 11'd64;    // period 128
      4'b0111: half_cnt = 11'd128;   // period 256
      4'b1000: half_cnt = 11'd256;   // period 512
      4'b1001: half_cnt = 11'd512;   // period 1024
      4'b1010: half_cnt = 11'd1024;  // period 2048
      4'b1011: half_cnt = 11'd2048;  // period 4096
      default: half_cnt = 11'd1;
    endcase
  endfunction

  // Registers
  logic [7:0] spcr_q;     // SPCR: bit0-1 SPR, 2 CPHA, 3 CPOL, 4 MSTR, 5 res, 6 SPE, 7 SPIE
  logic [7:0] sper_q;     // SPER: bit0-1 ESPR, 2-5 res, 6-7 ICNT
  logic       spif_q;
  logic       wcol_q;
  logic       inta_q;
  logic       ack_q;
  logic [7:0] dat_q;

  // FIFOs
  logic [7:0] wmem [4];
  logic [7:0] rmem [4];
  logic [1:0] wrp, wwp, rrp, rwp;
  logic [2:0] wcnt, rcnt;

  // Transfer engine
  logic       busy;
  logic [3:0] ecnt;
  logic [10:0] hcnt;
  logic       sck_r;
  logic       mosi_r;
  logic [7:0] tx_sh;
  logic [7:0] rx_sh;
  logic [1:0] blk;

  // Combinational helpers
  logic       acc;
  logic       wr_spcr, wr_spsr, wr_spdr, wr_sper, rd_spdr;
  logic       spe;
  logic [10:0] half;
  logic       hdone;
  logic       start;
  logic       complete;
  logic       push_w, push_r, wcol_set;
  logic [7:0] rx_full;
  logic [7:0] rd_val;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_q;
    wr_spcr  = acc & we_i & (adr_i == 2'd0);
    wr_spsr  = acc & we_i & (adr_i == 2'd1);
    wr_spdr  = acc & we_i & (adr_i == 2'd2);
    wr_sper  = acc & we_i & (adr_i == 2'd3);
    rd_spdr  = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
    spe      = spcr_q[6];
    half     = half_cnt({sper_q[1:0], spcr_q[1:0]});
    hdone    = busy & (hcnt == (half - 11'd1));
    start    = spe & ~busy & (wcnt != 3'd0);
    complete = hdone & (ecnt == 4'd15);
    push_w   = wr_spdr & spe & (wcnt != 3'd4);
    wcol_set = wr_spdr & spe & (wcnt == 3'd4);
    push_r   = complete & (rcnt != 3'd4);
    rx_full  = {rx_sh[6:0], miso_i};

    case (adr_i)
      2'd0: rd_val = spcr_q;
      2'd1: rd_val = {spif_q, wcol_q, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                      (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2: rd_val = rmem[rrp];
      default: rd_val = sper_q;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      inta_q <= 1'b0;
      ack_q  <= 1'b0;
      dat_q  <= 8'h00;
      wrp <= 2'd0;
      wwp <= 2'd0;
      rrp <= 2'd0;
      rwp <= 2'd0;
      wcnt <= 3'd0;
      rcnt <= 3'd0;
      busy <= 1'b0;
      ecnt <= 4'd0;
      hcnt <= 11'd0;
      sck_r <= 1'b0;
      mosi_r <= 1'b0;
      tx_sh <= 8'h00;
      rx_sh <= 8'h00;
      blk <= 2'd0;
    end else begin
      ack_q  <= acc;
      if (acc) dat_q <= rd_val;
      inta_q <= spif_q & spcr_q[7];

      // Bus register writes
      if (wr_spcr) spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr_sper) sper_q <= dat_i;
      if (wr_spsr) begin
        if (dat_i[7]) spif_q <= 1'b0;
        if (dat_i[6]) wcol_q <= 1'b0;
      end
      if (wcol_set) wcol_q <= 1'b1;
      if (complete && (blk == sper_q[7:6])) spif_q <= 1'b1;

      // Write FIFO
      if (push_w) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (start) wrp <= wrp + 2'd1;
      wcnt <= wcnt + {2'b00, push_w} - {2'b00, start};

      // Read FIFO
      if (push_r) begin
        rmem[rwp] <= rx_full;
        rwp <= rwp + 2'd1;
      end
      if (rd_spdr) rrp <= rrp + 2'd1;
      rcnt <= rcnt + {2'b00, push_r} - {2'b00, rd_spdr};

      // Block counter
      if (complete) begin
        if (blk == sper_q[7:6]) blk <= 2'd0;
        else                    blk <= blk + 2'd1;
      end

      // Transfer engine
      if (!busy) begin
        sck_r <= spcr_q[3];
        if (start) begin
          busy   <= 1'b1;
          hcnt   <= 11'd0;
          ecnt   <= 4'd0;
          tx_sh  <= wmem[wrp];
          mosi_r <= wmem[wrp][7];
        end
      end else begin
        if (hdone) begin
          hcnt <= 11'd0;
          sck_r <= ~sck_r;
          ecnt <= ecnt + 4'd1;
          if (!ecnt[0]) begin
            // leading edge
            if (spcr_q[2]) mosi_r <= tx_sh[7];
          end else begin
            // trailing edge
            rx_sh <= rx_full;
            tx_sh <= {tx_sh[6:0], 1'b0};
            if (!spcr_q[2]) mosi_r <= tx_sh[6];
            if (ecnt == 4'd15) busy <= 1'b0;
          end
        end else begin
          hcnt <= hcnt + 11'd1;
        end
      end

      // Disabled core: clear everything (overrides above)
      if (!spe) begin
        busy  <= 1'b0;
        ecnt  <= 4'd0;
        hcnt  <= 11'd0;
        sck_r <= spcr_q[3];
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        blk   <= 2'd0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
      end
    end
  end

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = inta_q;
  assign sck_o  = spcr_q[6] & sck_r;
  assign mosi_o = mosi_r;

endmodule
