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
  logic [7:0] spcr_q;     // [7]SPIE [6]SPE [5]rsv [4]MSTR(=1) [3]CPOL [2]CPHA [1:0]SPR
  logic [7:0] sper_q;     // [1:0]ESPR [5:2]rsv [7:6]ICNT
  logic       spif_q;
  logic       wcol_q;
  logic       ack_q;
  logic [7:0] dat_q;
  logic       inta_q;
  logic       sck_q;
  logic       mosi_q;

  // ---------------- FIFOs ----------------
  logic [7:0] wf_mem [0:3];
  logic [1:0] wf_wp, wf_rp;
  logic [2:0] wf_cnt;
  logic [7:0] rf_mem [0:3];
  logic [1:0] rf_wp, rf_rp;
  logic [2:0] rf_cnt;

  // ---------------- engine state ----------------
  logic        busy_q;
  logic [4:0]  ecnt_q;     // ticks completed in current byte
  logic [10:0] hcnt_q;     // half-period counter
  logic [7:0]  txs_q;      // transmit shift register
  logic [7:0]  rx_q;       // receive shift register
  logic [1:0]  bcnt_q;     // transfers counted towards SPIF block

  // ---------------- combinational helpers ----------------
  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [10:0] hm1;
  logic [7:0]  rmux;
  logic [7:0]  rx_next;
  logic        acc, wr_spdr, rd_spdr, wf_push, wcol_set;
  logic        eng_pop, tick, eng_done, sample_ev, drive_ev;

  assign spe   = spcr_q[6];
  assign cpol  = spcr_q[3];
  assign cpha  = spcr_q[2];
  assign rate  = {sper_q[1:0], spcr_q[1:0]};

  assign acc      = cyc_i & stb_i & ~ack_q;
  assign wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
  assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2) & (rf_cnt != 3'd0);
  assign wf_push  = wr_spdr & (wf_cnt != 3'd4);
  assign wcol_set = wr_spdr & (wf_cnt == 3'd4);
  assign eng_pop  = spe & ~busy_q & (wf_cnt != 3'd0);
  assign tick     = spe & busy_q & (hcnt_q == hm1);
  assign eng_done = tick & (ecnt_q == 5'd15);
  assign sample_ev = cpha ? ecnt_q[0] : ~ecnt_q[0];
  assign drive_ev  = cpha ? ~ecnt_q[0] : ecnt_q[0];
  assign rx_next   = cpha ? {rx_q[6:0], miso_i} : rx_q;

  always_comb begin
    case (rate)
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
      4'b1011: hm1 = 11'd2047;
      default: hm1 = 11'd0;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0:    rmux = spcr_q;
      2'd1:    rmux = {spif_q, wcol_q, 2'b00, (wf_cnt == 3'd4), (wf_cnt == 3'd0),
                       (rf_cnt == 3'd4), (rf_cnt == 3'd0)};
      2'd2:    rmux = rf_mem[rf_rp];
      default: rmux = sper_q;
    endcase
  end

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      ack_q   <= 1'b0;
      dat_q   <= 8'h00;
      inta_q  <= 1'b0;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
      wf_wp   <= 2'd0;
      wf_rp   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_wp   <= 2'd0;
      rf_rp   <= 2'd0;
      rf_cnt  <= 3'd0;
      busy_q  <= 1'b0;
      ecnt_q  <= 5'd0;
      hcnt_q  <= 11'd0;
      txs_q   <= 8'h00;
      rx_q    <= 8'h00;
      bcnt_q  <= 2'd0;
    end else begin
      // ---- bus interface ----
      ack_q  <= acc;
      inta_q <= spif_q & spcr_q[7];

      if (acc & ~we_i) dat_q <= rmux;

      if (acc & we_i) begin
        case (adr_i)
          2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: sper_q <= dat_i;
          default: ;
        endcase
      end

      if (wf_push) begin
        wf_mem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (wcol_set) wcol_q <= 1'b1;
      if (rd_spdr) rf_rp <= rf_rp + 2'd1;

      // ---- FIFO counts ----
      if (eng_pop) wf_rp <= wf_rp + 2'd1;
      wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, eng_pop};
      rf_cnt <= rf_cnt + {2'b00, eng_done} - {2'b00, rd_spdr};
      if (eng_done) begin
        rf_mem[rf_wp] <= rx_next;
        rf_wp <= rf_wp + 2'd1;
      end

      // ---- transfer engine ----
      if (eng_pop) begin
        busy_q <= 1'b1;
        ecnt_q <= 5'd0;
        hcnt_q <= 11'd0;
        txs_q  <= cpha ? wf_mem[wf_rp] : {wf_mem[wf_rp][6:0], 1'b0};
        if (!cpha) mosi_q <= wf_mem[wf_rp][7];
      end else if (busy_q) begin
        if (hcnt_q == hm1) begin
          hcnt_q <= 11'd0;
          ecnt_q <= ecnt_q + 5'd1;
          sck_q  <= ~sck_q;
          if (sample_ev) rx_q <= {rx_q[6:0], miso_i};
          if (drive_ev) begin
            mosi_q <= txs_q[7];
            txs_q  <= {txs_q[6:0], 1'b0};
          end
          if (ecnt_q == 5'd15) begin
            busy_q <= 1'b0;
            if (bcnt_q == sper_q[7:6]) begin
              spif_q <= 1'b1;
              bcnt_q <= 2'd0;
            end else begin
              bcnt_q <= bcnt_q + 2'd1;
            end
          end
        end else begin
          hcnt_q <= hcnt_q + 11'd1;
        end
      end else begin
        sck_q <= cpol;
      end

      // ---- disable: core reset of transfer state (highest priority) ----
      if (!spe) begin
        busy_q  <= 1'b0;
        ecnt_q  <= 5'd0;
        hcnt_q  <= 11'd0;
        sck_q   <= 1'b0;
        wf_wp   <= 2'd0;
        wf_rp   <= 2'd0;
        wf_cnt  <= 3'd0;
        rf_wp   <= 2'd0;
        rf_rp   <= 2'd0;
        rf_cnt  <= 3'd0;
        spif_q  <= 1'b0;
        wcol_q  <= 1'b0;
        bcnt_q  <= 2'd0;
      end
    end
  end

endmodule
