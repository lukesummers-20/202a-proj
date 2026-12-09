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
  // Registers and state
  // ------------------------------------------------------------------
  logic [7:0]  spcr_q;      // address 0
  logic [7:0]  sper_q;      // address 3
  logic        spif_q;
  logic        wcol_q;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic        busy_q;
  logic [3:0]  k_q;         // sck toggle index within byte (0..15)
  logic [10:0] cnt_q;       // clk cycles within half period
  logic [10:0] lim;         // half period - 1
  logic [7:0]  tx_q;
  logic [7:0]  rx_q;
  logic [1:0]  bcnt_q;      // transfers counted towards SPIF block
  logic        sck_q;

  logic [7:0]  wmem [4];
  logic [1:0]  wrp_q, wrd_q;
  logic [2:0]  wcnt_q;
  logic [7:0]  rmem [4];
  logic [1:0]  rwp_q, rrd_q;
  logic [2:0]  rcnt_q;

  // ------------------------------------------------------------------
  // Combinational helpers
  // ------------------------------------------------------------------
  logic        spe, cpha, cpol;
  logic [1:0]  icnt;
  logic [3:0]  rate;
  logic        acc, wr_acc, rd_acc;
  logic        tog, sample, shft, done, start;
  logic        wpush, rpush, rpop;
  logic [7:0]  rx_final;
  logic [7:0]  rdmux;

  always_comb begin
    spe   = spcr_q[6];
    cpha  = spcr_q[2];
    cpol  = spcr_q[3];
    icnt  = sper_q[7:6];
    rate  = {sper_q[1:0], spcr_q[1:0]};

    unique case (rate)
      4'd0:    lim = 11'd0;
      4'd1:    lim = 11'd1;
      4'd2:    lim = 11'd3;
      4'd3:    lim = 11'd15;
      4'd4:    lim = 11'd31;
      4'd5:    lim = 11'd7;
      4'd6:    lim = 11'd63;
      4'd7:    lim = 11'd127;
      4'd8:    lim = 11'd255;
      4'd9:    lim = 11'd511;
      4'd10:   lim = 11'd1023;
      4'd11:   lim = 11'd2047;
      default: lim = 11'd2047;
    endcase

    acc    = cyc_i & stb_i & ~ack_q;
    wr_acc = acc & we_i;
    rd_acc = acc & ~we_i;

    tog    = busy_q & (cnt_q == lim);
    done   = tog & (k_q == 4'd15);
    // leading edges are even k when CPHA=0, odd k when CPHA=1
    sample = tog & (cpha ? k_q[0] : ~k_q[0]);
    // mosi advances at trailing edges (CPHA=0) or leading edges after the first (CPHA=1)
    shft   = tog & (cpha ? (~k_q[0] & (k_q != 4'd0)) : k_q[0]);

    start  = spe & ~busy_q & (wcnt_q != 3'd0);
    wpush  = spe & wr_acc & (adr_i == 2'd2) & (wcnt_q != 3'd4);
    rpush  = done & (rcnt_q != 3'd4);
    rpop   = spe & rd_acc & (adr_i == 2'd2) & (rcnt_q != 3'd0);

    rx_final = cpha ? {rx_q[6:0], miso_i} : rx_q;

    unique case (adr_i)
      2'd0:    rdmux = spcr_q;
      2'd1:    rdmux = {spif_q, wcol_q, 2'b00, (wcnt_q == 3'd4), (wcnt_q == 3'd0),
                        (rcnt_q == 3'd4), (rcnt_q == 3'd0)};
      2'd2:    rdmux = rmem[rrd_q];
      default: rdmux = sper_q;
    endcase
  end

  always_comb begin
    dat_o  = dat_q;
    ack_o  = ack_q;
    sck_o  = sck_q;
    mosi_o = tx_q[7];
    inta_o = spcr_q[7] & spif_q;
  end

  // ------------------------------------------------------------------
  // Data memories (no reset needed)
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wrp_q] <= dat_i;
    if (rpush) rmem[rwp_q] <= rx_final;
  end

  // ------------------------------------------------------------------
  // Main sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      ack_q  <= 1'b0;
      dat_q  <= 8'h00;
      busy_q <= 1'b0;
      k_q    <= 4'd0;
      cnt_q  <= 11'd0;
      tx_q   <= 8'h00;
      rx_q   <= 8'h00;
      bcnt_q <= 2'd0;
      sck_q  <= 1'b0;
      wrp_q  <= 2'd0;
      wrd_q  <= 2'd0;
      wcnt_q <= 3'd0;
      rwp_q  <= 2'd0;
      rrd_q  <= 2'd0;
      rcnt_q <= 3'd0;
    end else begin
      ack_q <= acc;
      if (acc) dat_q <= rdmux;

      // SPCR: MSTR always reads 1
      if (wr_acc && adr_i == 2'd0)
        spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      // SPER
      if (wr_acc && adr_i == 2'd3)
        sper_q <= dat_i;

      if (!spe) begin
        // core disabled: abandon everything
        busy_q <= 1'b0;
        k_q    <= 4'd0;
        cnt_q  <= 11'd0;
        sck_q  <= 1'b0;
        wrp_q  <= 2'd0;
        wrd_q  <= 2'd0;
        wcnt_q <= 3'd0;
        rwp_q  <= 2'd0;
        rrd_q  <= 2'd0;
        rcnt_q <= 3'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        bcnt_q <= 2'd0;
      end else begin
        // bit-rate counter and sck
        if (!busy_q || tog) cnt_q <= 11'd0;
        else                cnt_q <= cnt_q + 11'd1;

        if (!busy_q)   sck_q <= cpol;
        else if (tog)  sck_q <= ~sck_q;

        // transfer control
        if (start) begin
          busy_q <= 1'b1;
          k_q    <= 4'd0;
        end else if (tog) begin
          k_q <= k_q + 4'd1;
          if (done) busy_q <= 1'b0;
        end

        // shift registers
        if (start)      tx_q <= wmem[wrd_q];
        else if (shft) tx_q <= {tx_q[6:0], 1'b0};

        if (sample) rx_q <= {rx_q[6:0], miso_i};

        // write FIFO pointers and count
        if (start) wrd_q <= wrd_q + 2'd1;
        if (wpush) wrp_q <= wrp_q + 2'd1;
        if (wpush && !start)      wcnt_q <= wcnt_q + 3'd1;
        else if (start && !wpush) wcnt_q <= wcnt_q - 3'd1;

        // read FIFO pointers and count
        if (rpush) rwp_q <= rwp_q + 2'd1;
        if (rpop)  rrd_q <= rrd_q + 2'd1;
        if (rpush && !rpop)      rcnt_q <= rcnt_q + 3'd1;
        else if (rpop && !rpush) rcnt_q <= rcnt_q - 3'd1;

        // SPSR writes clear flags
        if (wr_acc && adr_i == 2'd1) begin
          if (dat_i[7]) spif_q <= 1'b0;
          if (dat_i[6]) wcol_q <= 1'b0;
        end

        // write collision
        if (wr_acc && adr_i == 2'd2 && wcnt_q == 3'd4)
          wcol_q <= 1'b1;

        // block counting and SPIF (set has priority)
        if (done) begin
          if (bcnt_q == icnt) begin
            spif_q <= 1'b1;
            bcnt_q <= 2'd0;
          end else begin
            bcnt_q <= bcnt_q + 2'd1;
          end
        end
      end
    end
  end

endmodule
