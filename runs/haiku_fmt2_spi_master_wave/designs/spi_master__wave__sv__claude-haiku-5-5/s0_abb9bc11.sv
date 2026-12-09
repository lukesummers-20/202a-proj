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
  logic [1:0]  spr_r, espr_r, icnt_r;
  logic        cpha_r, cpol_r, rsv5_r, spe_r, spie_r;
  logic [3:0]  rsv_er_r;
  logic        spif_r, wcol_r;
  logic        sck_r;
  logic        busy_r;
  logic [11:0] hcnt_r;
  logic [3:0]  ecnt_r;
  logic [7:0]  txs_r, rxs_r;
  logic [1:0]  xcnt_r;

  logic [7:0]  wf_mem [0:3];
  logic [7:0]  rf_mem [0:3];
  logic [1:0]  wf_wp_r, wf_rp_r, rf_wp_r, rf_rp_r;
  logic [2:0]  wf_cnt_r, rf_cnt_r;

  // ---------------- combinational signals ----------------
  logic [11:0] half_m1;
  logic        bus_go, bus_wr, bus_rd;
  logic        wf_empty, wf_full, rf_empty, rf_full;
  logic        edge_now, last_edge, sample_now, present_now, start;
  logic [7:0]  rx_full, rd_mux, wf_head;
  logic        wpush, wpop, rpush, rpop;

  // ---------------- decode ----------------
  assign bus_go   = cyc_i & stb_i & ~ack_o;
  assign bus_wr   = bus_go & we_i;
  assign bus_rd   = bus_go & ~we_i;

  assign wf_empty = (wf_cnt_r == 3'd0);
  assign wf_full  = (wf_cnt_r == 3'd4);
  assign rf_empty = (rf_cnt_r == 3'd0);
  assign rf_full  = (rf_cnt_r == 3'd4);
  assign wf_head  = wf_mem[wf_rp_r];

  // rate code {ESPR, SPR} -> (half period in clk cycles) - 1
  always_comb begin
    case ({espr_r, spr_r})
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

  // read multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_mux = {spie_r, spe_r, rsv5_r, 1'b1, cpol_r, cpha_r, spr_r};
      2'd1:    rd_mux = {spif_r, wcol_r, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_mux = rf_empty ? 8'h00 : rf_mem[rf_rp_r];
      default: rd_mux = {icnt_r, rsv_er_r, espr_r};
    endcase
  end

  // engine decode
  assign edge_now   = busy_r & (hcnt_r == half_m1);
  assign last_edge  = edge_now & (ecnt_r == 4'd15);
  assign sample_now = edge_now & (cpha_r ? ecnt_r[0] : ~ecnt_r[0]);
  assign present_now = edge_now &
                       (cpha_r ? (~ecnt_r[0] & (ecnt_r != 4'd0))
                               : (ecnt_r[0] & (ecnt_r != 4'd15)));
  assign rx_full    = sample_now ? {rxs_r[6:0], miso_i} : rxs_r;
  assign start      = ~busy_r & spe_r & ~wf_empty;

  // FIFO control
  assign wpush = bus_wr & (adr_i == 2'd2) & spe_r & ~wf_full;
  assign wpop  = start;
  assign rpush = last_edge & ~rf_full;
  assign rpop  = bus_rd & (adr_i == 2'd2) & ~rf_empty;

  assign sck_o  = sck_r & spe_r;
  assign mosi_o = txs_r[7] ^ txs_r[7] ^ mosi_q;

  logic mosi_q;
  assign mosi_q = mosi_r_int;
  logic mosi_r_int;

  // ---------------- FIFO memories (no reset) ----------------
  always_ff @(posedge clk_i) begin
    if (wpush) wf_mem[wf_wp_r] <= dat_i;
    if (rpush) rf_mem[rf_wp_r] <= rx_full;
  end

  // ---------------- main sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spr_r      <= 2'd0;
      cpha_r     <= 1'b0;
      cpol_r     <= 1'b0;
      rsv5_r     <= 1'b0;
      spe_r      <= 1'b0;
      spie_r     <= 1'b0;
      espr_r     <= 2'd0;
      rsv_er_r   <= 4'd0;
      icnt_r     <= 2'd0;
      spif_r     <= 1'b0;
      wcol_r     <= 1'b0;
      sck_r      <= 1'b0;
      busy_r     <= 1'b0;
      hcnt_r     <= 12'd0;
      ecnt_r     <= 4'd0;
      txs_r      <= 8'd0;
      rxs_r      <= 8'd0;
      xcnt_r     <= 2'd0;
      wf_wp_r    <= 2'd0;
      wf_rp_r    <= 2'd0;
      wf_cnt_r   <= 3'd0;
      rf_wp_r    <= 2'd0;
      rf_rp_r    <= 2'd0;
      rf_cnt_r   <= 3'd0;
      ack_o      <= 1'b0;
      inta_o     <= 1'b0;
      dat_o      <= 8'd0;
      mosi_r_int <= 1'b0;
    end else begin
      // acknowledge: one cycle per access
      ack_o <= bus_go;
      if (bus_go) dat_o <= rd_mux;

      // bus register writes
      if (bus_wr) begin
        case (adr_i)
          2'd0: begin
            spr_r    <= dat_i[1:0];
            cpha_r   <= dat_i[2];
            cpol_r   <= dat_i[3];
            rsv5_r   <= dat_i[5];
            spe_r    <= dat_i[6];
            spie_r   <= dat_i[7];
          end
          2'd1: begin
            if (dat_i[7]) spif_r <= 1'b0;
            if (dat_i[6]) wcol_r <= 1'b0;
          end
          2'd3: begin
            espr_r   <= dat_i[1:0];
            rsv_er_r <= dat_i[5:2];
            icnt_r   <= dat_i[7:6];
          end
          default: ;
        endcase
      end

      // write collision
      if (bus_wr & (adr_i == 2'd2) & spe_r & wf_full) wcol_r <= 1'b1;

      // write FIFO pointers / count
      if (wpush) wf_wp_r <= wf_wp_r + 2'd1;
      if (wpop)  wf_rp_r <= wf_rp_r + 2'd1;
      case ({wpush, wpop})
        2'b10:   wf_cnt_r <= wf_cnt_r + 3'd1;
        2'b01:   wf_cnt_r <= wf_cnt_r - 3'd1;
        default: wf_cnt_r <= wf_cnt_r;
      endcase

      // read FIFO pointers / count
      if (rpush) rf_wp_r <= rf_wp_r + 2'd1;
      if (rpop)  rf_rp_r <= rf_rp_r + 2'd1;
      case ({rpush, rpop})
        2'b10:   rf_cnt_r <= rf_cnt_r + 3'd1;
        2'b01:   rf_cnt_r <= rf_cnt_r - 3'd1;
        default: rf_cnt_r <= rf_cnt_r;
      endcase

      // transfer engine
      if (start) begin
        busy_r     <= 1'b1;
        hcnt_r     <= 12'd0;
        ecnt_r     <= 4'd0;
        mosi_r_int <= wf_head[7];
        txs_r      <= {wf_head[6:0], 1'b0};
      end else if (busy_r) begin
        if (edge_now) begin
          hcnt_r <= 12'd0;
          ecnt_r <= ecnt_r + 4'd1;
          sck_r  <= ~sck_r;
          if (sample_now) rxs_r <= {rxs_r[6:0], miso_i};
          if (present_now) begin
            mosi_r_int <= txs_r[7];
            txs_r      <= {txs_r[6:0], 1'b0};
          end
          if (last_edge) begin
            busy_r <= 1'b0;
            if (xcnt_r == icnt_r) begin
              xcnt_r <= 2'd0;
              spif_r <= 1'b1;
            end else begin
              xcnt_r <= xcnt_r + 2'd1;
            end
          end
        end else begin
          hcnt_r <= hcnt_r + 12'd1;
        end
      end else begin
        sck_r <= cpol_r;
      end

      // interrupt request
      inta_o <= spif_r & spie_r;

      // disabled core: clear everything (overrides above)
      if (!spe_r) begin
        busy_r   <= 1'b0;
        spif_r   <= 1'b0;
        wcol_r   <= 1'b0;
        xcnt_r   <= 2'd0;
        wf_wp_r  <= 2'd0;
        wf_rp_r  <= 2'd0;
        wf_cnt_r <= 3'd0;
        rf_wp_r  <= 2'd0;
        rf_rp_r  <= 2'd0;
        rf_cnt_r <= 3'd0;
      end
    end
  end

endmodule
