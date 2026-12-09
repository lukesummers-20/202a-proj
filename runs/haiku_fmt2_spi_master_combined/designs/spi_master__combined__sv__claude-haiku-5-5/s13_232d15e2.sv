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

  // ---------------- state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wf [0:3];
  logic [7:0]  rf [0:3];
  logic [1:0]  wf_rd, wf_wr, rf_rd, rf_wr;
  logic [2:0]  wf_cnt, rf_cnt;
  logic        busy;
  logic [3:0]  ecnt;
  logic [10:0] hcnt;
  logic [7:0]  sh, rx;
  logic [1:0]  bcnt;

  // ---------------- decode ----------------
  logic        spe, cpol, cpha, spe_nx, acc;
  logic [3:0]  rate;
  logic [10:0] hfull;
  logic        wf_empty, wf_full, rf_empty, rf_full;
  logic        start, tick, wr_spdr, rd_spdr, wf_push, rf_pop, comp;
  logic        sh_ev, smp_ev;
  logic [7:0]  rdval, rf_din, wf_head;

  assign spe     = spcr[6];
  assign cpol    = spcr[3];
  assign cpha    = spcr[2];
  assign rate    = {sper[1:0], spcr[1:0]};
  assign acc     = cyc_i & stb_i & ~ack_o;
  assign spe_nx  = (acc & we_i & (adr_i == 2'd0)) ? dat_i[6] : spe;

  assign wf_empty = (wf_cnt == 3'd0);
  assign wf_full  = (wf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);
  assign wf_head  = wf[wf_rd];

  assign start   = spe & ~busy & ~wf_empty;
  assign tick    = busy & (hcnt == 11'd0);
  assign comp    = tick & (ecnt == 4'd15);
  assign sh_ev   = tick & (cpha ? ~ecnt[0] : (ecnt[0] & (ecnt != 4'd15)));
  assign smp_ev  = tick & (cpha ? ecnt[0] : ~ecnt[0]);

  assign wr_spdr = acc & we_i  & (adr_i == 2'd2);
  assign rd_spdr = acc & ~we_i & (adr_i == 2'd2);
  assign wf_push = wr_spdr & spe & ~wf_full;
  assign rf_pop  = rd_spdr & ~rf_empty;
  assign rf_din  = cpha ? {rx[6:0], miso_i} : rx;

  // half period minus one, in clk_i cycles
  always_comb begin
    case (rate)
      4'b0000: hfull = 11'd0;
      4'b0001: hfull = 11'd1;
      4'b0010: hfull = 11'd3;
      4'b0011: hfull = 11'd15;
      4'b0100: hfull = 11'd31;
      4'b0101: hfull = 11'd7;
      4'b0110: hfull = 11'd63;
      4'b0111: hfull = 11'd127;
      4'b1000: hfull = 11'd255;
      4'b1001: hfull = 11'd511;
      4'b1010: hfull = 11'd1023;
      4'b1011: hfull = 11'd2047;
      default: hfull = 11'd0;
    endcase
  end

  // read data mux
  always_comb begin
    case (adr_i)
      2'd0:    rdval = spcr;
      2'd1:    rdval = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rdval = rf[rf_rd];
      default: rdval = sper;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      wf_rd  <= 2'd0;
      wf_wr  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_rd  <= 2'd0;
      rf_wr  <= 2'd0;
      rf_cnt <= 3'd0;
      busy   <= 1'b0;
      ecnt   <= 4'd0;
      hcnt   <= 11'd0;
      sh     <= 8'h00;
      rx     <= 8'h00;
      bcnt   <= 2'd0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      if (acc & ~we_i) dat_o <= rdval;

      // register writes
      if (acc & we_i & (adr_i == 2'd0)) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (acc & we_i & (adr_i == 2'd3)) sper <= dat_i;
      if (acc & we_i & (adr_i == 2'd1)) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (wr_spdr & spe & wf_full) wcol <= 1'b1;
      if (wf_push) wf[wf_wr] <= dat_i;

      if (!spe_nx) begin
        // disabled: abandon everything
        busy   <= 1'b0;
        ecnt   <= 4'd0;
        hcnt   <= 11'd0;
        bcnt   <= 2'd0;
        sck_o  <= 1'b0;
        wf_rd  <= 2'd0;
        wf_wr  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_rd  <= 2'd0;
        rf_wr  <= 2'd0;
        rf_cnt <= 3'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
      end else begin
        // write FIFO bookkeeping
        if (wf_push) wf_wr <= wf_wr + 2'd1;
        wf_cnt <= wf_cnt + (wf_push ? 3'd1 : 3'd0) - (start ? 3'd1 : 3'd0);

        // read FIFO bookkeeping
        if (rf_pop) rf_rd <= rf_rd + 2'd1;
        rf_cnt <= rf_cnt + (comp ? 3'd1 : 3'd0) - (rf_pop ? 3'd1 : 3'd0);

        // transfer engine
        if (start) begin
          busy   <= 1'b1;
          ecnt   <= 4'd0;
          hcnt   <= hfull;
          mosi_o <= wf_head[7];
          sh     <= cpha ? wf_head : {wf_head[6:0], 1'b0};
          wf_rd  <= wf_rd + 2'd1;
          sck_o  <= cpol;
        end else if (busy) begin
          if (hcnt != 11'd0) begin
            hcnt <= hcnt - 11'd1;
          end else begin
            hcnt  <= hfull;
            sck_o <= ~sck_o;
            ecnt  <= ecnt + 4'd1;
            if (sh_ev) begin
              mosi_o <= sh[7];
              sh     <= {sh[6:0], 1'b0};
            end
            if (smp_ev) rx <= {rx[6:0], miso_i};
            if (comp) begin
              busy <= 1'b0;
              rf[rf_wr] <= rf_din;
              rf_wr <= rf_wr + 2'd1;
              if (bcnt == sper[7:6]) begin
                bcnt <= 2'd0;
                spif <= 1'b1;
              end else begin
                bcnt <= bcnt + 2'd1;
              end
            end
          end
        end else begin
          sck_o <= cpol;
        end
      end
    end
  end

endmodule
