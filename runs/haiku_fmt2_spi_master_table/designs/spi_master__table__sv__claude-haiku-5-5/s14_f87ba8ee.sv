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

  // ---------------- register state ----------------
  logic [7:0]  spcr_q;
  logic [7:0]  sper_q;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic        spif_q;
  logic        wcol_q;
  logic [1:0]  tcnt_q;

  logic [7:0]  wf_mem [0:3];
  logic [1:0]  wf_rp_q, wf_wp_q;
  logic [2:0]  wf_cnt_q;

  logic [7:0]  rf_mem [0:3];
  logic [1:0]  rf_rp_q, rf_wp_q;
  logic [2:0]  rf_cnt_q;

  logic        busy_q;
  logic [4:0]  hc_q;      // half-period counter 0..16 (0 = pre-half)
  logic [10:0] div_q;     // clk cycles within current half period
  logic [7:0]  tx_q;
  logic [7:0]  rx_q;

  // ---------------- decode / combinational ----------------
  logic        spe, cpol, cpha;
  logic [1:0]  icnt;
  logic [3:0]  code;
  logic [10:0] hm1;
  logic        acc, wr, rd;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic [7:0]  wf_head, rf_head;
  logic [7:0]  rd_mux;
  logic        tick, end_tick, start, shift_en;
  logic        wf_push, wf_pop, wcol_set, rf_push, rf_pop;

  assign spe   = spcr_q[6];
  assign cpol  = spcr_q[3];
  assign cpha  = spcr_q[2];
  assign icnt  = sper_q[7:6];
  assign code  = {sper_q[1:0], spcr_q[1:0]};

  always_comb begin
    case (code)
      4'b0000: hm1 = 11'd0;
      4'b0001: hm1 = 11'd1;
      4'b0010: hm1 = 11'd3;
      4'b0011: hm1 = 11'd15;
      4'b0100: hm1 = 11'd31;
      4'b0101: hm1 = 11'd7;
      4'b0110: hm1 = 11'd63;
      4'b0111: hm1 = 11'd127;
      4'b1000: hm1 = 11'd255;
      4'b1001: hm1 = 11'd511;
      4'b1010: hm1 = 11'd1023;
      default: hm1 = 11'd2047;
    endcase
  end

  assign acc = cyc_i & stb_i & ~ack_q;
  assign wr  = acc & we_i;
  assign rd  = acc & ~we_i;

  assign wf_full  = wf_cnt_q[2];
  assign wf_empty = (wf_cnt_q == 3'd0);
  assign rf_full  = rf_cnt_q[2];
  assign rf_empty = (rf_cnt_q == 3'd0);

  assign wf_head = wf_mem[wf_rp_q];
  assign rf_head = rf_mem[rf_rp_q];

  assign tick     = busy_q & (div_q == hm1);
  assign end_tick = tick & (hc_q == 5'd16);
  assign start    = spe & ~wf_empty & (~busy_q | end_tick);
  assign shift_en = cpha ? (~hc_q[0] & (hc_q != 5'd0)) : hc_q[0];

  assign wf_push  = wr & (adr_i == 2'd2) & spe & ~wf_full;
  assign wcol_set = wr & (adr_i == 2'd2) & spe & wf_full;
  assign wf_pop   = start;
  assign rf_push  = end_tick;
  assign rf_pop   = rd & (adr_i == 2'd2) & ~rf_empty;

  always_comb begin
    case (adr_i)
      2'd0:    rd_mux = spcr_q;
      2'd1:    rd_mux = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_mux = rf_head;
      default: rd_mux = sper_q;
    endcase
  end

  // ---------------- outputs ----------------
  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign inta_o = spif_q & spcr_q[7];
  assign sck_o  = spe & (cpol ^ hc_q[0]);
  assign mosi_o = tx_q[7];

  // ---------------- FIFO memories (no reset needed) ----------------
  always_ff @(posedge clk_i) begin
    if (wf_push) wf_mem[wf_wp_q] <= dat_i;
    if (rf_push) rf_mem[rf_wp_q] <= rx_q;
  end

  // ---------------- control, flags, FIFO pointers, engine ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      ack_q   <= 1'b0;
      dat_q   <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      tcnt_q  <= 2'd0;
      wf_rp_q <= 2'd0;
      wf_wp_q <= 2'd0;
      wf_cnt_q <= 3'd0;
      rf_rp_q <= 2'd0;
      rf_wp_q <= 2'd0;
      rf_cnt_q <= 3'd0;
      busy_q  <= 1'b0;
      hc_q    <= 5'd0;
      div_q   <= 11'd0;
      tx_q    <= 8'h00;
      rx_q    <= 8'h00;
    end else begin
      // bus interface
      ack_q <= acc;
      if (rd) dat_q <= rd_mux;
      if (wr && adr_i == 2'd0) spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr && adr_i == 2'd3) sper_q <= dat_i;

      // flags
      if (!spe) begin
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        tcnt_q <= 2'd0;
      end else begin
        if (wr && adr_i == 2'd1) begin
          if (dat_i[7]) spif_q <= 1'b0;
          if (dat_i[6]) wcol_q <= 1'b0;
        end
        if (wcol_set) wcol_q <= 1'b1;
        if (end_tick) begin
          if (tcnt_q == icnt) begin
            tcnt_q <= 2'd0;
            spif_q <= 1'b1;
          end else begin
            tcnt_q <= tcnt_q + 2'd1;
          end
        end
      end

      // FIFOs and transfer engine
      if (!spe) begin
        wf_rp_q  <= 2'd0;
        wf_wp_q  <= 2'd0;
        wf_cnt_q <= 3'd0;
        rf_rp_q  <= 2'd0;
        rf_wp_q  <= 2'd0;
        rf_cnt_q <= 3'd0;
        busy_q   <= 1'b0;
        hc_q     <= 5'd0;
        div_q    <= 11'd0;
      end else begin
        if (wf_push) wf_wp_q <= wf_wp_q + 2'd1;
        if (wf_pop)  wf_rp_q <= wf_rp_q + 2'd1;
        wf_cnt_q <= wf_cnt_q + {2'b0, wf_push} - {2'b0, wf_pop};

        if (rf_push) rf_wp_q <= rf_wp_q + 2'd1;
        if (rf_pop)  rf_rp_q <= rf_rp_q + 2'd1;
        rf_cnt_q <= rf_cnt_q + {2'b0, rf_push} - {2'b0, rf_pop};

        if (start) begin
          busy_q <= 1'b1;
          hc_q   <= 5'd0;
          div_q  <= 11'd0;
          tx_q   <= wf_head;
        end else if (busy_q) begin
          if (tick) begin
            div_q <= 11'd0;
            if (hc_q == 5'd16) begin
              busy_q <= 1'b0;
              hc_q   <= 5'd0;
            end else begin
              hc_q <= hc_q + 5'd1;
              if (hc_q[0]) rx_q <= {rx_q[6:0], miso_i};
              if (shift_en) tx_q <= {tx_q[6:0], 1'b0};
            end
          end else begin
            div_q <= div_q + 11'd1;
          end
        end
      end
    end
  end

endmodule
