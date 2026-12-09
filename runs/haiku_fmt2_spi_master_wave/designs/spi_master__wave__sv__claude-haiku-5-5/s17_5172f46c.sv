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

  // Half-period (in clk cycles) minus one, from rate code {ESPR, SPR}
  function automatic logic [11:0] half_m1(input logic [3:0] code);
    begin
      case (code)
        4'b0000: half_m1 = 12'd0;
        4'b0001: half_m1 = 12'd1;
        4'b0010: half_m1 = 12'd3;
        4'b0011: half_m1 = 12'd15;
        4'b0100: half_m1 = 12'd31;
        4'b0101: half_m1 = 12'd7;
        4'b0110: half_m1 = 12'd63;
        4'b0111: half_m1 = 12'd127;
        4'b1000: half_m1 = 12'd255;
        4'b1001: half_m1 = 12'd511;
        4'b1010: half_m1 = 12'd1023;
        4'b1011: half_m1 = 12'd2047;
        default: half_m1 = 12'd0;
      endcase
    end
  endfunction

  // configuration registers
  logic [1:0] spr_q, espr_q;
  logic       cpha_q, cpol_q, rsv_c_q, spe_q, spie_q;
  logic [3:0] rsv_e_q;
  logic [1:0] icnt_q;

  // status / engine
  logic       spif_q, wcol_q;
  logic       busy_q;
  logic [11:0] hcnt_q;
  logic [4:0] ecnt_q;
  logic [7:0] tx_q, rx_q;
  logic [1:0] tcnt_q;
  logic       ack_q_unused;

  // FIFOs
  logic [7:0] wf_mem [0:3];
  logic [7:0] rf_mem [0:3];
  logic [1:0] wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0] wf_cnt, rf_cnt;

  // combinational helpers
  logic        acc, bus_wr, bus_rd;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic        start, toggle, xfer_end;
  logic        wf_push, rf_push, rf_pop;
  logic        sample_now, shift_now;
  logic [11:0] hm1;
  logic [7:0]  rx_next;
  logic [7:0]  spcr_v, spsr_v, rd_v;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign bus_wr   = acc & we_i;
  assign bus_rd   = acc & ~we_i;
  assign wf_full  = wf_cnt[2];
  assign wf_empty = (wf_cnt == 3'd0);
  assign rf_full  = rf_cnt[2];
  assign rf_empty = (rf_cnt == 3'd0);

  assign hm1        = half_m1({espr_q, spr_q});
  assign sample_now = cpha_q ? ecnt_q[0] : ~ecnt_q[0];
  assign shift_now  = cpha_q ? (~ecnt_q[0] & (ecnt_q != 5'd0)) : ecnt_q[0];
  assign toggle     = busy_q & (hcnt_q == hm1);
  assign xfer_end   = toggle & (ecnt_q == 5'd15);
  assign start      = spe_q & ~busy_q & ~wf_empty;
  assign rx_next    = sample_now ? {rx_q[6:0], miso_i} : rx_q;

  assign wf_push = bus_wr & (adr_i == 2'd2) & spe_q & ~wf_full;
  assign rf_push = xfer_end & ~rf_full;
  assign rf_pop  = bus_rd & (adr_i == 2'd2) & ~rf_empty;

  assign spcr_v = {spie_q, spe_q, rsv_c_q, 1'b1, cpol_q, cpha_q, spr_q};
  assign spsr_v = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

  always_comb begin
    case (adr_i)
      2'd0:    rd_v = spcr_v;
      2'd1:    rd_v = spsr_v;
      2'd2:    rd_v = rf_mem[rf_rp];
      default: rd_v = {icnt_q, rsv_e_q, espr_q};
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spr_q   <= 2'd0;
      espr_q  <= 2'd0;
      cpha_q  <= 1'b0;
      cpol_q  <= 1'b0;
      rsv_c_q <= 1'b0;
      spe_q   <= 1'b0;
      spie_q  <= 1'b0;
      rsv_e_q <= 4'd0;
      icnt_q  <= 2'd0;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      busy_q  <= 1'b0;
      hcnt_q  <= 12'd0;
      ecnt_q  <= 5'd0;
      tx_q    <= 8'd0;
      rx_q    <= 8'd0;
      tcnt_q  <= 2'd0;
      wf_wp   <= 2'd0;
      wf_rp   <= 2'd0;
      rf_wp   <= 2'd0;
      rf_rp   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_cnt  <= 3'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
      inta_o  <= 1'b0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
    end else begin
      ack_o  <= acc;
      if (acc) dat_o <= rd_v;
      inta_o <= spif_q & spie_q;

      // SPCR write (always accepted)
      if (bus_wr && adr_i == 2'd0) begin
        spr_q   <= dat_i[1:0];
        cpha_q  <= dat_i[2];
        cpol_q  <= dat_i[3];
        rsv_c_q <= dat_i[5];
        spe_q   <= dat_i[6];
        spie_q  <= dat_i[7];
      end

      // SPER write (always accepted)
      if (bus_wr && adr_i == 2'd3) begin
        espr_q  <= dat_i[1:0];
        rsv_e_q <= dat_i[5:2];
        icnt_q  <= dat_i[7:6];
      end

      if (!spe_q) begin
        // core disabled: flush everything
        busy_q <= 1'b0;
        sck_o  <= 1'b0;
        hcnt_q <= 12'd0;
        ecnt_q <= 5'd0;
        tcnt_q <= 2'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_cnt <= 3'd0;
      end else begin
        // SPSR write: clear flags
        if (bus_wr && adr_i == 2'd1) begin
          if (dat_i[7]) spif_q <= 1'b0;
          if (dat_i[6]) wcol_q <= 1'b0;
        end
        // SPDR write while write FIFO full: collision
        if (bus_wr && adr_i == 2'd2 && wf_full) wcol_q <= 1'b1;

        // write FIFO
        if (wf_push) begin
          wf_mem[wf_wp] <= dat_i;
          wf_wp <= wf_wp + 2'd1;
        end
        if (start) wf_rp <= wf_rp + 2'd1;
        wf_cnt <= wf_cnt + {2'b0, wf_push} - {2'b0, start};

        // read FIFO
        if (rf_push) begin
          rf_mem[rf_wp] <= rx_next;
          rf_wp <= rf_wp + 2'd1;
        end
        if (rf_pop) rf_rp <= rf_rp + 2'd1;
        rf_cnt <= rf_cnt + {2'b0, rf_push} - {2'b0, rf_pop};

        // transfer engine
        if (start) begin
          busy_q <= 1'b1;
          hcnt_q <= 12'd0;
          ecnt_q <= 5'd0;
          tx_q   <= wf_mem[wf_rp];
          mosi_o <= wf_mem[wf_rp][7];
        end else if (busy_q) begin
          if (toggle) begin
            hcnt_q <= 12'd0;
            sck_o  <= ~sck_o;
            ecnt_q <= ecnt_q + 5'd1;
            if (sample_now) rx_q <= rx_next;
            if (shift_now) begin
              tx_q   <= {tx_q[6:0], 1'b0};
              mosi_o <= tx_q[6];
            end
            if (xfer_end) begin
              busy_q <= 1'b0;
              if (tcnt_q == icnt_q) begin
                spif_q <= 1'b1;
                tcnt_q <= 2'd0;
              end else begin
                tcnt_q <= tcnt_q + 2'd1;
              end
            end
          end else begin
            hcnt_q <= hcnt_q + 12'd1;
          end
        end else begin
          sck_o <= cpol_q;
        end
      end
    end
  end

endmodule
