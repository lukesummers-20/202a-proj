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
  logic [7:0] spcr;
  logic [7:0] sper;
  logic       spif;
  logic       wcol;
  logic       ack;
  logic [7:0] dat_q;

  logic [7:0] wf_mem [4];
  logic [1:0] wf_wp, wf_rp;
  logic [2:0] wf_cnt;

  logic [7:0] rf_mem [4];
  logic [1:0] rf_wp, rf_rp;
  logic [2:0] rf_cnt;

  logic       busy;
  logic       sck;
  logic [7:0] txsh;
  logic [7:0] rxsh;
  logic [10:0] hcnt;
  logic [4:0] ecnt;
  logic [1:0] tcnt;

  // ---------------- decoded fields ----------------
  logic spe, cpol, cpha;
  logic [1:0] spr, espr, icnt;
  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign spr  = spcr[1:0];
  assign icnt = sper[7:6];
  assign espr = sper[1:0];

  // ---------------- combinational control ----------------
  logic acc, wr_acc, rd_acc;
  logic spcr_wr, spsr_wr, spdr_wr, sper_wr;
  logic spe_next;
  logic wf_full, wf_empty, rf_full, rf_empty;
  logic [3:0]  code;
  logic [10:0] hm1;
  logic tick, leading, trailing, done, start;
  logic spdr_push, wcol_set, wf_pop, rf_pop, rx_push;
  logic [7:0] rx_full;
  logic [7:0] rd_val;

  assign acc     = cyc_i & stb_i & ~ack;
  assign wr_acc  = acc & we_i;
  assign rd_acc  = acc & ~we_i;
  assign spcr_wr = wr_acc & (adr_i == 2'd0);
  assign spsr_wr = wr_acc & (adr_i == 2'd1);
  assign spdr_wr = wr_acc & (adr_i == 2'd2);
  assign sper_wr = wr_acc & (adr_i == 2'd3);
  assign spe_next = spcr_wr ? dat_i[6] : spe;

  assign wf_empty = (wf_cnt == 3'd0);
  assign wf_full  = (wf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);

  assign code = {espr, spr};

  // half-period minus one, in clk cycles
  always_comb begin
    case (code)
      4'd0:    hm1 = 11'd0;
      4'd1:    hm1 = 11'd1;
      4'd2:    hm1 = 11'd3;
      4'd3:    hm1 = 11'd15;
      4'd4:    hm1 = 11'd31;
      4'd5:    hm1 = 11'd7;
      4'd6:    hm1 = 11'd63;
      4'd7:    hm1 = 11'd127;
      4'd8:    hm1 = 11'd255;
      4'd9:    hm1 = 11'd511;
      4'd10:   hm1 = 11'd1023;
      4'd11:   hm1 = 11'd2047;
      default: hm1 = 11'd0;
    endcase
  end

  assign tick     = busy & (hcnt == hm1);
  assign leading  = (sck == cpol);
  assign trailing = (sck != cpol);
  assign done     = tick & (ecnt == 5'd1);
  assign start    = spe & ~busy & ~wf_empty;

  assign spdr_push = spdr_wr & spe & ~wf_full;
  assign wcol_set  = spdr_wr & spe & wf_full;
  assign wf_pop    = start;
  assign rf_pop    = rd_acc & (adr_i == 2'd2) & ~rf_empty;
  assign rx_push   = done;
  assign rx_full   = {rxsh[6:0], miso_i};

  // ---------------- read mux ----------------
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr;
      2'd1:    rd_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_val = rf_mem[rf_rp];
      default: rd_val = sper;
    endcase
  end

  // ---------------- outputs ----------------
  always_comb begin
    inta_o = spif & spcr[7];
  end

  always_comb begin
    mosi_o = txsh[7];
  end

  always_comb begin
    sck_o = sck;
  end

  always_comb begin
    ack_o = ack;
  end

  always_comb begin
    dat_o = dat_q;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack    <= 1'b0;
      dat_q  <= 8'h00;
      wf_wp  <= 2'd0;
      wf_rp  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_wp  <= 2'd0;
      rf_rp  <= 2'd0;
      rf_cnt <= 3'd0;
      busy   <= 1'b0;
      sck    <= 1'b0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      hcnt   <= 11'd0;
      ecnt   <= 5'd0;
      tcnt   <= 2'd0;
    end else begin
      ack <= acc;

      if (acc & ~we_i) dat_q <= rd_val;

      // register writes
      if (spcr_wr) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (sper_wr) sper <= dat_i;

      if (spsr_wr) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (wcol_set) wcol <= 1'b1;

      // write FIFO
      if (spdr_push) begin
        wf_mem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (wf_pop) wf_rp <= wf_rp + 2'd1;
      if (spdr_push && !wf_pop)       wf_cnt <= wf_cnt + 3'd1;
      else if (wf_pop && !spdr_push)  wf_cnt <= wf_cnt - 3'd1;

      // read FIFO
      if (rx_push) begin
        rf_mem[rf_wp] <= rx_full;
        rf_wp <= rf_wp + 2'd1;
      end
      if (rf_pop) rf_rp <= rf_rp + 2'd1;
      if (rx_push && !rf_pop)       rf_cnt <= rf_cnt + 3'd1;
      else if (rf_pop && !rx_push)  rf_cnt <= rf_cnt - 3'd1;

      // transfer engine
      if (busy) begin
        if (tick) begin
          hcnt <= 11'd0;
          sck  <= ~sck;
          ecnt <= ecnt - 5'd1;
          if (trailing) rxsh <= rx_full;
          if (trailing && !cpha)                 txsh <= txsh << 1;
          if (leading && cpha && (ecnt != 5'd16)) txsh <= txsh << 1;
          if (done) busy <= 1'b0;
        end else begin
          hcnt <= hcnt + 11'd1;
        end
      end else if (start) begin
        busy <= 1'b1;
        hcnt <= 11'd0;
        ecnt <= 5'd16;
        txsh <= wf_mem[wf_rp];
        sck  <= cpol;
      end else begin
        sck <= cpol;
      end

      // transfer completion: SPIF block counting
      if (done) begin
        if (tcnt == icnt) begin
          spif <= 1'b1;
          tcnt <= 2'd0;
        end else begin
          tcnt <= tcnt + 2'd1;
        end
      end

      // disable: highest priority, clears everything
      if (!spe_next) begin
        busy   <= 1'b0;
        sck    <= 1'b0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        tcnt   <= 2'd0;
        hcnt   <= 11'd0;
        ecnt   <= 5'd0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
        rf_cnt <= 3'd0;
      end
    end
  end

endmodule
