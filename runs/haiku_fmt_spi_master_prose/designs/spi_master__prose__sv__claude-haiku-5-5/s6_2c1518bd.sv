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

  typedef enum logic {S_IDLE = 1'b0, S_ACTIVE = 1'b1} state_t;

  state_t      state;
  logic [7:0]  spcr, sper;
  logic [7:0]  wf_mem [0:3];
  logic [7:0]  rf_mem [0:3];
  logic [1:0]  wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0]  wf_cnt, rf_cnt;
  logic [11:0] cnt, lim;
  logic [3:0]  k;
  logic [7:0]  txs, rxs;
  logic        spif, wcol;
  logic [1:0]  tcount;

  logic        spe, cpol, cpha;
  logic        acc, acc_wr, acc_rd, wcol_set;
  logic        wf_push, wf_pop, rf_pop, rf_push;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic        sample_now, shift_now, byte_done;
  logic [7:0]  rx_full, rdata;
  logic [3:0]  rate;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign rate = {sper[1:0], spcr[1:0]};

  assign acc     = cyc_i & stb_i & ~ack_o;
  assign acc_wr  = acc & we_i;
  assign acc_rd  = acc & ~we_i;

  assign wf_full  = (wf_cnt == 3'd4);
  assign wf_empty = (wf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);

  assign wcol_set = acc_wr && (adr_i == 2'd2) && spe && wf_full;
  assign wf_push  = acc_wr && (adr_i == 2'd2) && spe && !wf_full;
  assign wf_pop   = (state == S_IDLE) && spe && !wf_empty;
  assign rf_pop   = acc_rd && (adr_i == 2'd2) && !rf_empty;

  assign sample_now = cpha ? k[0] : ~k[0];
  assign shift_now  = cpha ? (~k[0] & (k != 4'd0)) : k[0];
  assign byte_done  = (state == S_ACTIVE) && (cnt == lim) && (k == 4'd15);
  assign rf_push    = byte_done;
  assign rx_full    = sample_now ? {rxs[6:0], miso_i} : rxs;

  assign mosi_o = txs[7];

  always_comb begin
    case (rate)
      4'd0:    lim = 12'd0;
      4'd1:    lim = 12'd1;
      4'd2:    lim = 12'd3;
      4'd3:    lim = 12'd15;
      4'd4:    lim = 12'd31;
      4'd5:    lim = 12'd7;
      4'd6:    lim = 12'd63;
      4'd7:    lim = 12'd127;
      4'd8:    lim = 12'd255;
      4'd9:    lim = 12'd511;
      4'd10:   lim = 12'd1023;
      4'd11:   lim = 12'd2047;
      default: lim = 12'd2047;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0:    rdata = spcr;
      2'd1:    rdata = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rdata = rf_mem[rf_rp];
      default: rdata = sper;
    endcase
  end

  always_comb begin
    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      state  <= S_IDLE;
      cnt    <= 12'd0;
      k      <= 4'd0;
      txs    <= 8'h00;
      rxs    <= 8'h00;
      sck_o  <= 1'b0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      tcount <= 2'd0;
      wf_wp  <= 2'd0;
      wf_rp  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_wp  <= 2'd0;
      rf_rp  <= 2'd0;
      rf_cnt <= 3'd0;
    end else begin
      ack_o <= acc;
      if (acc) dat_o <= rdata;

      if (acc_wr && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (acc_wr && adr_i == 2'd3) sper <= dat_i;

      if (acc_wr && adr_i == 2'd1) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end

      if (!spe) begin
        state  <= S_IDLE;
        cnt    <= 12'd0;
        k      <= 4'd0;
        sck_o  <= 1'b0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        tcount <= 2'd0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
        rf_cnt <= 3'd0;
      end else begin
        if (wcol_set) wcol <= 1'b1;

        // write FIFO
        if (wf_push) begin
          wf_mem[wf_wp] <= dat_i;
          wf_wp <= wf_wp + 2'd1;
        end
        if (wf_pop) wf_rp <= wf_rp + 2'd1;
        wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

        // read FIFO
        if (rf_push) begin
          rf_mem[rf_wp] <= rx_full;
          rf_wp <= rf_wp + 2'd1;
        end
        if (rf_pop) rf_rp <= rf_rp + 2'd1;
        rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

        // transfer engine
        case (state)
          S_IDLE: begin
            sck_o <= cpol;
            if (wf_pop) begin
              txs   <= wf_mem[wf_rp];
              state <= S_ACTIVE;
              k     <= 4'd0;
              cnt   <= 12'd0;
            end
          end
          S_ACTIVE: begin
            if (cnt == lim) begin
              cnt   <= 12'd0;
              k     <= k + 4'd1;
              sck_o <= cpol ^ ~k[0];
              if (sample_now) rxs <= {rxs[6:0], miso_i};
              if (shift_now)  txs <= {txs[6:0], 1'b0};
              if (byte_done) begin
                state <= S_IDLE;
                if (tcount == sper[7:6]) begin
                  spif   <= 1'b1;
                  tcount <= 2'd0;
                end else begin
                  tcount <= tcount + 2'd1;
                end
              end
            end else begin
              cnt <= cnt + 12'd1;
            end
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
