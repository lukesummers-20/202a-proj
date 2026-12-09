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
  // Half-period (in clk cycles, minus one) from the rate code
  // ------------------------------------------------------------------
  function automatic logic [10:0] half_m1_f(input logic [3:0] code);
    logic [10:0] r;
    case (code)
      4'd0:    r = 11'd0;
      4'd1:    r = 11'd1;
      4'd2:    r = 11'd3;
      4'd3:    r = 11'd15;
      4'd4:    r = 11'd31;
      4'd5:    r = 11'd7;
      4'd6:    r = 11'd63;
      4'd7:    r = 11'd127;
      4'd8:    r = 11'd255;
      4'd9:    r = 11'd511;
      4'd10:   r = 11'd1023;
      4'd11:   r = 11'd2047;
      default: r = 11'd0;
    endcase
    return r;
  endfunction

  // ------------------------------------------------------------------
  // State
  // ------------------------------------------------------------------
  logic [7:0]  spcr_q;      // reset 0x10
  logic [7:0]  sper_q;      // reset 0x00
  logic        spif_q;
  logic        wcol_q;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic        inta_q;
  logic        sck_q;
  logic        mosi_q;

  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  logic        busy;
  logic [3:0]  ecnt;
  logic [10:0] hcnt;
  logic [7:0]  tx_sh;
  logic [7:0]  rx_sh;
  logic [1:0]  blk;

  // ------------------------------------------------------------------
  // Combinational helpers
  // ------------------------------------------------------------------
  logic        acc;
  logic        wr_spdr, rd_spdr;
  logic        spe_n;
  logic        wfull, wempty, rfull, rempty;
  logic        start, complete, shift_en, tick;
  logic        w_push, w_pop, r_push, r_pop;
  logic [2:0]  wcnt_n, rcnt_n;
  logic [7:0]  rmux, rx_next, whead;
  logic [10:0] hm1;

  always_comb begin
    acc     = cyc_i & stb_i & ~ack_q;
    wr_spdr = acc & we_i  & (adr_i == 2'd2);
    rd_spdr = acc & ~we_i & (adr_i == 2'd2);

    spe_n = spcr_q[6];
    if (acc & we_i & (adr_i == 2'd0)) spe_n = dat_i[6];

    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    whead   = wmem[wrp];
    rx_next = {rx_sh[6:0], miso_i};
    hm1     = half_m1_f({sper_q[1:0], spcr_q[1:0]});

    tick     = busy & (hcnt == hm1);
    start    = ~busy & ~wempty;
    complete = tick & (ecnt == 4'd15);
    shift_en = tick & (ecnt != 4'd0) & (ecnt != 4'd15) & (ecnt[0] ^ spcr_q[2]);

    w_push = spe_n & wr_spdr & ~wfull;
    w_pop  = start;
    r_pop  = spe_n & rd_spdr & ~rempty;
    r_push = spe_n & complete & (~rfull | r_pop);

    case ({w_push, w_pop})
      2'b10:   wcnt_n = wcnt + 3'd1;
      2'b01:   wcnt_n = wcnt - 3'd1;
      default: wcnt_n = wcnt;
    endcase

    case ({r_push, r_pop})
      2'b10:   rcnt_n = rcnt + 3'd1;
      2'b01:   rcnt_n = rcnt - 3'd1;
      default: rcnt_n = rcnt;
    endcase

    // Register read mux
    case (adr_i)
      2'd0:    rmux = spcr_q | 8'h10;
      2'd1:    rmux = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rmux = rmem[rrp];
      default: rmux = sper_q;
    endcase
  end

  // ------------------------------------------------------------------
  // Memories (no reset needed)
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i) begin
    if (w_push) wmem[wwp] <= dat_i;
    if (r_push) rmem[rwp] <= rx_next;
  end

  // ------------------------------------------------------------------
  // Control, status and SPI engine
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      ack_q  <= 1'b0;
      dat_q  <= 8'h00;
      inta_q <= 1'b0;
      sck_q  <= 1'b0;
      mosi_q <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      ecnt   <= 4'd0;
      hcnt   <= 11'd0;
      tx_sh  <= 8'h00;
      rx_sh  <= 8'h00;
      blk    <= 2'd0;
    end else begin
      ack_q <= acc;

      if (acc & ~we_i) dat_q <= rmux;

      if (acc & we_i & (adr_i == 2'd0)) spcr_q <= dat_i | 8'h10;
      if (acc & we_i & (adr_i == 2'd3)) sper_q <= dat_i;

      if (acc & we_i & (adr_i == 2'd1)) begin
        if (dat_i[7]) spif_q <= 1'b0;
        if (dat_i[6]) wcol_q <= 1'b0;
      end

      inta_q <= spif_q & spcr_q[7];

      if (!spe_n) begin
        // core disabled: abandon everything
        sck_q <= 1'b0;
        busy  <= 1'b0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        blk   <= 2'd0;
        ecnt  <= 4'd0;
        hcnt  <= 11'd0;
      end else begin
        if (wr_spdr & wfull) wcol_q <= 1'b1;

        if (w_push) wwp <= wwp + 2'd1;
        if (w_pop)  wrp <= wrp + 2'd1;
        wcnt <= wcnt_n;

        if (r_push) rwp <= rwp + 2'd1;
        if (r_pop)  rrp <= rrp + 2'd1;
        rcnt <= rcnt_n;

        if (!busy) begin
          sck_q <= spcr_q[3];
          if (start) begin
            busy  <= 1'b1;
            tx_sh <= whead;
            mosi_q <= whead[7];
            hcnt  <= 11'd0;
            ecnt  <= 4'd0;
          end
        end else begin
          if (hcnt == hm1) begin
            hcnt  <= 11'd0;
            sck_q <= ~sck_q;
            ecnt  <= ecnt + 4'd1;
            if (ecnt[0]) rx_sh <= rx_next;
            if (shift_en) begin
              tx_sh  <= tx_sh << 1;
              mosi_q <= tx_sh[6];
            end
            if (complete) begin
              busy <= 1'b0;
              if (blk == sper_q[7:6]) begin
                blk    <= 2'd0;
                spif_q <= 1'b1;
              end else begin
                blk <= blk + 2'd1;
              end
            end
          end else begin
            hcnt <= hcnt + 11'd1;
          end
        end
      end
    end
  end

  // ------------------------------------------------------------------
  // Outputs
  // ------------------------------------------------------------------
  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

endmodule
