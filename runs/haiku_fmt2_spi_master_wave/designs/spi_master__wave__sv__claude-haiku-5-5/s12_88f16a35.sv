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

  // Half-period in clk cycles minus one, selected by rate code {ESPR, SPR}
  function automatic logic [11:0] half_m1(input logic [3:0] code);
    case (code)
      4'd0:    half_m1 = 12'd0;     // period 2
      4'd1:    half_m1 = 12'd1;     // period 4
      4'd2:    half_m1 = 12'd3;     // period 8
      4'd3:    half_m1 = 12'd15;    // period 32
      4'd4:    half_m1 = 12'd31;    // period 64
      4'd5:    half_m1 = 12'd7;     // period 16
      4'd6:    half_m1 = 12'd63;    // period 128
      4'd7:    half_m1 = 12'd127;   // period 256
      4'd8:    half_m1 = 12'd255;   // period 512
      4'd9:    half_m1 = 12'd511;   // period 1024
      4'd10:   half_m1 = 12'd1023;  // period 2048
      4'd11:   half_m1 = 12'd2047;  // period 4096
      default: half_m1 = 12'd0;
    endcase
  endfunction

  // Registers
  logic [1:0] spr, espr, icnt;
  logic       cpha, cpol, rsv_c, spe, spie;
  logic [3:0] rsv_e;
  logic       spif, wcol;

  logic [7:0] wmem [4];
  logic [7:0] rmem [4];
  logic [1:0] wrp, wwp, rrp, rwp;
  logic [2:0] wcnt, rcnt;

  logic        active;
  logic [3:0]  k;
  logic [11:0] div;
  logic [7:0]  txsh, rxsh;
  logic [2:0]  nb;
  logic [1:0]  bcnt;

  // Combinational signals
  logic        acc;
  logic [11:0] hm1;
  logic        tick, samp;
  logic [7:0]  rx_byte;
  logic        wr_push, wr_coll, wr_pop;
  logic        rd_pop, rd_push;
  logic        tr_done;
  logic        spif_clr, wcol_clr;
  logic [7:0]  rd_val;

  always_comb begin
    acc     = cyc_i & stb_i & ~ack_o;
    hm1     = half_m1({espr, spr});
    tick    = (div == hm1);
    samp    = (k[0] == cpha);
    rx_byte = {rxsh[6:0], miso_i};

    wr_push = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
    wr_coll = acc & we_i & (adr_i == 2'd2) & spe & (wcnt == 3'd4);
    wr_pop  = spe & ~active & (wcnt != 3'd0);

    rd_pop  = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
    rd_push = spe & active & tick & samp & (nb == 3'd7) & (rcnt != 3'd4);

    tr_done  = spe & active & tick & (k == 4'd15);

    spif_clr = acc & we_i & (adr_i == 2'd1) & dat_i[7];
    wcol_clr = acc & we_i & (adr_i == 2'd1) & dat_i[6];

    case (adr_i)
      2'd0:    rd_val = {spie, spe, rsv_c, 1'b1, cpol, cpha, spr};
      2'd1:    rd_val = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                         (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2:    rd_val = rmem[rrp];
      default: rd_val = {icnt, rsv_e, espr};
    endcase

    inta_o = spif & spie;
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spr     <= 2'd0;
      cpha    <= 1'b0;
      cpol    <= 1'b0;
      rsv_c   <= 1'b0;
      spe     <= 1'b0;
      spie    <= 1'b0;
      espr    <= 2'd0;
      rsv_e   <= 4'd0;
      icnt    <= 2'd0;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wrp     <= 2'd0;
      wwp     <= 2'd0;
      wcnt    <= 3'd0;
      rrp     <= 2'd0;
      rwp     <= 2'd0;
      rcnt    <= 3'd0;
      active  <= 1'b0;
      k       <= 4'd0;
      div     <= 12'd0;
      txsh    <= 8'd0;
      rxsh    <= 8'd0;
      nb      <= 3'd0;
      bcnt    <= 2'd0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
    end else begin
      ack_o <= acc;
      if (acc) dat_o <= rd_val;

      // Configuration register writes
      if (acc && we_i && (adr_i == 2'd0)) begin
        spr   <= dat_i[1:0];
        cpha  <= dat_i[2];
        cpol  <= dat_i[3];
        rsv_c <= dat_i[5];
        spe   <= dat_i[6];
        spie  <= dat_i[7];
      end
      if (acc && we_i && (adr_i == 2'd3)) begin
        espr  <= dat_i[1:0];
        rsv_e <= dat_i[5:2];
        icnt  <= dat_i[7:6];
      end

      if (!spe) begin
        // Core disabled: abandon everything
        active <= 1'b0;
        sck_o  <= 1'b0;
        bcnt   <= 2'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wcnt   <= 3'd0;
        wrp    <= 2'd0;
        wwp    <= 2'd0;
        rcnt   <= 3'd0;
        rrp    <= 2'd0;
        rwp    <= 2'd0;
      end else begin
        // Write FIFO
        if (wr_push) begin
          wmem[wwp] <= dat_i;
          wwp       <= wwp + 2'd1;
        end
        if (wr_pop) wrp <= wrp + 2'd1;
        if (wr_push && !wr_pop)      wcnt <= wcnt + 3'd1;
        else if (wr_pop && !wr_push) wcnt <= wcnt - 3'd1;

        // Read FIFO
        if (rd_push) begin
          rmem[rwp] <= rx_byte;
          rwp       <= rwp + 2'd1;
        end
        if (rd_pop) rrp <= rrp + 2'd1;
        if (rd_push && !rd_pop)      rcnt <= rcnt + 3'd1;
        else if (rd_pop && !rd_push) rcnt <= rcnt - 3'd1;

        // Write collision flag
        if (wr_coll)       wcol <= 1'b1;
        else if (wcol_clr) wcol <= 1'b0;

        // Transfer-count / SPIF flag
        if (tr_done && (bcnt == icnt)) begin
          spif <= 1'b1;
          bcnt <= 2'd0;
        end else begin
          if (tr_done) bcnt <= bcnt + 2'd1;
          if (spif_clr) spif <= 1'b0;
        end

        // Clock and shift engine
        if (!active) begin
          sck_o <= cpol;
          if (wr_pop) begin
            active <= 1'b1;
            k      <= 4'd0;
            div    <= 12'd0;
            txsh   <= wmem[wrp];
            mosi_o <= wmem[wrp][7];
            nb     <= 3'd0;
          end
        end else begin
          if (tick) begin
            div   <= 12'd0;
            sck_o <= ~sck_o;
            if (samp) begin
              rxsh <= rx_byte;
              nb   <= nb + 3'd1;
            end
            if ((k != 4'd0) && !samp) begin
              txsh   <= txsh << 1;
              mosi_o <= txsh[6];
            end
            if (k == 4'd15) begin
              active <= 1'b0;
            end else begin
              k <= k + 4'd1;
            end
          end else begin
            div <= div + 12'd1;
          end
        end
      end
    end
  end

endmodule
