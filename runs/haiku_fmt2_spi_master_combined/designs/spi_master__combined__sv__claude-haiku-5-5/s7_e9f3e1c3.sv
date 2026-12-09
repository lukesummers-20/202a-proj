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
  logic [7:0]  spcr_q;
  logic [7:0]  sper_q;
  logic        spif_q;
  logic        wcol_q;
  logic        busy_q;
  logic [11:0] hcnt_q;
  logic [3:0]  ecnt_q;
  logic [1:0]  bcnt_q;
  logic [7:0]  tx_sh_q;
  logic [7:0]  rx_sh_q;

  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wf_wp_q, wf_rp_q, rf_wp_q, rf_rp_q;
  logic [2:0]  wf_cnt_q, rf_cnt_q;

  // ---------------- combinational signals ----------------
  logic        spie, spe, cpol, cpha;
  logic [1:0]  spr, espr, icnt;
  logic [3:0]  rate;
  logic [11:0] half;
  logic        tick, done;
  logic        acc, wr_spcr, wr_sper, wr_spsr, wr_spdr, rd_spdr;
  logic        wf_empty, wf_full, rf_empty, rf_full;
  logic        start_xfer, push_w, pop_r;
  logic [7:0]  rx_next, rd_val;

  always_comb begin
    spie = spcr_q[7];
    spe  = spcr_q[6];
    cpha = spcr_q[2];
    cpol = spcr_q[3];
    spr  = spcr_q[1:0];
    icnt = sper_q[7:6];
    espr = sper_q[1:0];
    rate = {espr, spr};
  end

  always_comb begin
    case (rate)
      4'b0000: half = 12'd1;
      4'b0001: half = 12'd2;
      4'b0010: half = 12'd4;
      4'b0011: half = 12'd16;
      4'b0100: half = 12'd32;
      4'b0101: half = 12'd8;
      4'b0110: half = 12'd64;
      4'b0111: half = 12'd128;
      4'b1000: half = 12'd256;
      4'b1001: half = 12'd512;
      4'b1010: half = 12'd1024;
      4'b1011: half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  always_comb begin
    acc      = cyc_i && stb_i && !ack_q_w;
    wr_spcr  = acc && we_i && (adr_i == 2'd0);
    wr_spsr  = acc && we_i && (adr_i == 2'd1);
    wr_spdr  = acc && we_i && (adr_i == 2'd2);
    wr_sper  = acc && we_i && (adr_i == 2'd3);
    rd_spdr  = acc && !we_i && (adr_i == 2'd2);
  end

  // ack_o is a register; its current value is used for the access qualifier
  logic ack_q_w;
  assign ack_q_w = ack_o;

  always_comb begin
    wf_empty = (wf_cnt_q == 3'd0);
    wf_full  = (wf_cnt_q == 3'd4);
    rf_empty = (rf_cnt_q == 3'd0);
    rf_full  = (rf_cnt_q == 3'd4);
  end

  always_comb tick = (hcnt_q == (half - 12'd1));
  always_comb done = busy_q && tick && (ecnt_q == 4'd15);

  always_comb begin
    start_xfer = !busy_q && spe && !wf_empty;
    push_w     = wr_spdr && !wf_full;
    pop_r      = rd_spdr && !rf_empty;
    rx_next    = {rx_sh_q[6:0], miso_i};
  end

  always_comb begin
    case (adr_i)
      2'd0:    rd_val = {spcr_q[7:5], 1'b1, spcr_q[3:0]};
      2'd1:    rd_val = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_val = rmem[rf_rp_q];
      default: rd_val = sper_q;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q   <= 8'h10;
      sper_q   <= 8'h00;
      spif_q   <= 1'b0;
      wcol_q   <= 1'b0;
      busy_q   <= 1'b0;
      hcnt_q   <= 12'd0;
      ecnt_q   <= 4'd0;
      bcnt_q   <= 2'd0;
      tx_sh_q  <= 8'd0;
      rx_sh_q  <= 8'd0;
      wf_wp_q  <= 2'd0;
      wf_rp_q  <= 2'd0;
      rf_wp_q  <= 2'd0;
      rf_rp_q  <= 2'd0;
      wf_cnt_q <= 3'd0;
      rf_cnt_q <= 3'd0;
      ack_o    <= 1'b0;
      inta_o   <= 1'b0;
      sck_o    <= 1'b0;
      mosi_o   <= 1'b0;
      dat_o    <= 8'd0;
    end else begin
      // bus interface
      ack_o  <= acc;
      inta_o <= spif_q & spie;
      if (acc && !we_i) dat_o <= rd_val;
      if (wr_spcr) spcr_q <= dat_i;
      if (wr_sper) sper_q <= dat_i;

      if (!spe) begin
        // disabled: abandon everything
        busy_q   <= 1'b0;
        hcnt_q   <= 12'd0;
        ecnt_q   <= 4'd0;
        bcnt_q   <= 2'd0;
        sck_o    <= 1'b0;
        spif_q   <= 1'b0;
        wcol_q   <= 1'b0;
        wf_wp_q  <= 2'd0;
        wf_rp_q  <= 2'd0;
        wf_cnt_q <= 3'd0;
        rf_wp_q  <= 2'd0;
        rf_rp_q  <= 2'd0;
        rf_cnt_q <= 3'd0;
      end else begin
        // SPSR flag clears
        if (wr_spsr && dat_i[7]) spif_q <= 1'b0;
        if (wr_spsr && dat_i[6]) wcol_q <= 1'b0;
        if (wr_spdr && wf_full)  wcol_q <= 1'b1;

        // write FIFO
        if (push_w) begin
          wmem[wf_wp_q] <= dat_i;
          wf_wp_q <= wf_wp_q + 2'd1;
        end
        if (start_xfer) wf_rp_q <= wf_rp_q + 2'd1;
        wf_cnt_q <= wf_cnt_q + (push_w ? 3'd1 : 3'd0) - (start_xfer ? 3'd1 : 3'd0);

        // read FIFO
        if (done) begin
          rmem[rf_wp_q] <= rx_next;
          rf_wp_q <= rf_wp_q + 2'd1;
        end
        if (pop_r) rf_rp_q <= rf_rp_q + 2'd1;
        rf_cnt_q <= rf_cnt_q + (done ? 3'd1 : 3'd0) - (pop_r ? 3'd1 : 3'd0);

        // transfer engine
        if (start_xfer) begin
          busy_q  <= 1'b1;
          hcnt_q  <= 12'd0;
          ecnt_q  <= 4'd0;
          sck_o   <= cpol;
          tx_sh_q <= cpha ? wmem[wf_rp_q] : {wmem[wf_rp_q][6:0], 1'b0};
          mosi_o  <= wmem[wf_rp_q][7];
        end else if (busy_q) begin
          if (tick) begin
            hcnt_q <= 12'd0;
            sck_o  <= ~sck_o;
            ecnt_q <= ecnt_q + 4'd1;
            // trailing edge: sample miso
            if (sck_o != cpol) rx_sh_q <= rx_next;
            // mosi update: CPHA=0 at trailing edges, CPHA=1 at leading edges
            if (cpha ? (sck_o == cpol) : (sck_o != cpol)) begin
              mosi_o  <= tx_sh_q[7];
              tx_sh_q <= {tx_sh_q[6:0], 1'b0};
            end
            if (done) busy_q <= 1'b0;
          end else begin
            hcnt_q <= hcnt_q + 12'd1;
          end
        end else begin
          sck_o  <= cpol;
          hcnt_q <= 12'd0;
          ecnt_q <= 4'd0;
        end

        // block counter and SPIF
        if (done) begin
          if (bcnt_q == icnt) begin
            bcnt_q <= 2'd0;
            spif_q <= 1'b1;
          end else begin
            bcnt_q <= bcnt_q + 2'd1;
          end
        end
      end
    end
  end

endmodule
