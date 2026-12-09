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
  // Registers
  // ------------------------------------------------------------------
  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q;
  logic [1:0]  xcnt_q;
  logic        busy_q;
  logic [3:0]  e_q;
  logic [10:0] hcnt_q;
  logic [7:0]  tx_q, rx_q;

  // FIFOs
  logic [7:0] wf_mem [0:3];
  logic [1:0] wf_wp, wf_rp;
  logic [2:0] wf_cnt;
  logic [7:0] rf_mem [0:3];
  logic [1:0] rf_wp, rf_rp;
  logic [2:0] rf_cnt;

  // ------------------------------------------------------------------
  // Combinational decode
  // ------------------------------------------------------------------
  logic        spe, cpol, cpha;
  logic [3:0]  code;
  logic [10:0] hmax;
  logic        acc, wr, rd, sspsr_wr;
  logic        wf_push, wcol_set, wf_pop, start;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic [7:0]  wf_head, rx_full, rd_val;
  logic        tick, done, rf_push, rf_pop;

  assign spe     = spcr_q[6];
  assign cpol    = spcr_q[3];
  assign cpha    = spcr_q[2];
  assign code    = {sper_q[1:0], spcr_q[1:0]};

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign wr        = acc & we_i;
  assign rd        = acc & ~we_i;
  assign sspsr_wr  = wr & (adr_i == 2'd1);

  assign wf_full   = wf_cnt[2];
  assign wf_empty  = (wf_cnt == 3'd0);
  assign rf_full   = rf_cnt[2];
  assign rf_empty  = (rf_cnt == 3'd0);

  assign wf_push   = wr & (adr_i == 2'd2) & spe & ~wf_full;
  assign wcol_set  = wr & (adr_i == 2'd2) & spe & wf_full;

  assign start     = spe & ~busy_q & ~wf_empty;
  assign wf_pop    = start;
  assign wf_head   = wf_mem[wf_rp];

  assign tick      = (hcnt_q == hmax);
  assign done      = spe & busy_q & tick & (e_q == 4'd15);
  assign rx_full   = {rx_q[6:0], miso_i};
  assign rf_push   = done;
  assign rf_pop    = rd & (adr_i == 2'd2) & ~rf_empty;

  // Half-period (clock cycles minus one) from rate code
  always_comb begin
    hmax = 11'd2047;
    case (code)
      4'd0:    hmax = 11'd0;
      4'd1:    hmax = 11'd1;
      4'd2:    hmax = 11'd3;
      4'd3:    hmax = 11'd15;
      4'd4:    hmax = 11'd31;
      4'd5:    hmax = 11'd7;
      4'd6:    hmax = 11'd63;
      4'd7:    hmax = 11'd127;
      4'd8:    hmax = 11'd255;
      4'd9:    hmax = 11'd511;
      4'd10:   hmax = 11'd1023;
      default: hmax = 11'd2047;
    endcase
  end

  // Read data mux
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr_q;
      2'd1:    rd_val = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_val = rf_empty ? 8'h00 : rf_mem[rf_rp];
      default: rd_val = sper_q;
    endcase
  end

  // Interrupt
  always_comb begin
    inta_o = spif_q & spcr_q[7];
  end

  // ------------------------------------------------------------------
  // Control registers, flags and SPI engine
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      xcnt_q  <= 2'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      busy_q  <= 1'b0;
      e_q     <= 4'd0;
      hcnt_q  <= 11'd0;
      tx_q    <= 8'h00;
      rx_q    <= 8'h00;
    end else begin
      ack_o <= acc;
      if (acc & ~we_i) dat_o <= rd_val;

      // Register writes (SPCR bit 4 always reads 1)
      if (wr && adr_i == 2'd0) spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr && adr_i == 2'd3) sper_q <= dat_i;

      // SPIF
      if (!spe)
        spif_q <= 1'b0;
      else if (done && (xcnt_q == sper_q[7:6]))
        spif_q <= 1'b1;
      else if (sspsr_wr && dat_i[7])
        spif_q <= 1'b0;

      // Block counter
      if (!spe)
        xcnt_q <= 2'd0;
      else if (done)
        xcnt_q <= (xcnt_q == sper_q[7:6]) ? 2'd0 : xcnt_q + 2'd1;

      // WCOL
      if (!spe)
        wcol_q <= 1'b0;
      else if (wcol_set)
        wcol_q <= 1'b1;
      else if (sspsr_wr && dat_i[6])
        wcol_q <= 1'b0;

      // SPI engine
      if (!spe) begin
        busy_q <= 1'b0;
        sck_o  <= 1'b0;
        e_q    <= 4'd0;
        hcnt_q <= 11'd0;
      end else if (!busy_q) begin
        sck_o  <= cpol;
        hcnt_q <= 11'd0;
        e_q    <= 4'd0;
        if (start) begin
          busy_q <= 1'b1;
          mosi_o <= wf_head[7];
          tx_q   <= cpha ? wf_head : {wf_head[6:0], 1'b0};
        end
      end else if (tick) begin
        hcnt_q <= 11'd0;
        e_q    <= e_q + 4'd1;
        if (!e_q[0]) begin
          // leading edge
          sck_o <= ~cpol;
          if (cpha) begin
            mosi_o <= tx_q[7];
            tx_q   <= {tx_q[6:0], 1'b0};
          end
        end else begin
          // trailing edge
          sck_o <= cpol;
          rx_q  <= rx_full;
          if (!cpha && (e_q != 4'd15)) begin
            mosi_o <= tx_q[7];
            tx_q   <= {tx_q[6:0], 1'b0};
          end
          if (e_q == 4'd15) busy_q <= 1'b0;
        end
      end else begin
        hcnt_q <= hcnt_q + 11'd1;
      end
    end
  end

  // ------------------------------------------------------------------
  // FIFO pointers and counts
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      wf_wp  <= 2'd0;
      wf_rp  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_wp  <= 2'd0;
      rf_rp  <= 2'd0;
      rf_cnt <= 3'd0;
    end else if (!spe) begin
      wf_wp  <= 2'd0;
      wf_rp  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_wp  <= 2'd0;
      rf_rp  <= 2'd0;
      rf_cnt <= 3'd0;
    end else begin
      if (wf_push) wf_wp <= wf_wp + 2'd1;
      if (wf_pop)  wf_rp <= wf_rp + 2'd1;
      wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

      if (rf_push) rf_wp <= rf_wp + 2'd1;
      if (rf_pop)  rf_rp <= rf_rp + 2'd1;
      rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};
    end
  end

  // FIFO storage (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wf_push) wf_mem[wf_wp] <= dat_i;
    if (rf_push) rf_mem[rf_wp] <= rx_full;
  end

endmodule
