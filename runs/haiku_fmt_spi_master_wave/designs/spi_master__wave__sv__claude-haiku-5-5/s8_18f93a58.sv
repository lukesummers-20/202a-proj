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

  // ---------------------------------------------------------------
  // Registers
  // ---------------------------------------------------------------
  logic [7:0]  spcr_q;      // control register, reset 0x10
  logic [7:0]  sper_q;      // extension register, reset 0x00
  logic        spif_q;
  logic        wcol_q;

  logic [7:0]  wf_mem [0:3];
  logic [1:0]  wf_rd, wf_wr;
  logic [2:0]  wf_cnt;

  logic [7:0]  rf_mem [0:3];
  logic [1:0]  rf_rd, rf_wr;
  logic [2:0]  rf_cnt;

  logic        busy_q;
  logic [3:0]  ecnt_q;      // edge index within a byte (0..15)
  logic [10:0] hcnt_q;      // clk counter within a half period
  logic [7:0]  sh_q;        // transmit shift register
  logic [7:0]  rsh_q;       // receive shift register
  logic [1:0]  blk_q;       // transfers counted towards SPIF

  // ---------------------------------------------------------------
  // Combinational decode
  // ---------------------------------------------------------------
  logic        spe, cpol, cpha, spie;
  logic [1:0]  icnt;
  logic [3:0]  rate;
  logic [10:0] hm1;
  logic [7:0]  rd_val;
  logic [7:0]  spsr_val, spcr_val;
  logic        acc, bus_wr, bus_rd;
  logic [2:0]  wf_total;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic        wf_push, wcol_set, start;
  logic        edge_now, last_edge, trailing;
  logic        rf_push, rf_pop, blk_done;
  logic [7:0]  rx_byte;

  always_comb begin
    spe  = spcr_q[6];
    cpol = spcr_q[3];
    cpha = spcr_q[2];
    spie = spcr_q[7];
    icnt = sper_q[7:6];
    rate = {sper_q[1:0], spcr_q[1:0]};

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

    acc    = cyc_i & stb_i & ~ack_o;
    bus_wr = acc & we_i;
    bus_rd = acc & ~we_i;

    // The byte being transmitted still counts towards fullness.
    wf_total = wf_cnt + {2'b00, busy_q};
    wf_full  = (wf_total == 3'd4);
    wf_empty = (wf_cnt == 3'd0);
    rf_full  = (rf_cnt == 3'd4);
    rf_empty = (rf_cnt == 3'd0);

    wf_push  = bus_wr & (adr_i == 2'd2) & spe & ~wf_full;
    wcol_set = bus_wr & (adr_i == 2'd2) & spe & wf_full;
    start    = spe & ~busy_q & ~wf_empty;

    edge_now  = busy_q & (hcnt_q == hm1);
    last_edge = edge_now & (ecnt_q == 4'd15);
    trailing  = ecnt_q[0];

    rf_push  = last_edge & ~rf_full;
    rf_pop   = bus_rd & (adr_i == 2'd2) & ~rf_empty;
    blk_done = last_edge & (blk_q == icnt);

    rx_byte  = {rsh_q[6:0], miso_i};

    spsr_val = {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
    spcr_val = {spcr_q[7:5], 1'b1, spcr_q[3:0]};

    case (adr_i)
      2'd0:    rd_val = spcr_val;
      2'd1:    rd_val = spsr_val;
      2'd2:    rd_val = rf_mem[rf_rd];
      default: rd_val = sper_q;
    endcase

    inta_o = spif_q & spie;
    mosi_o = sh_q[7];
  end

  // ---------------------------------------------------------------
  // FIFO storage (no reset needed)
  // ---------------------------------------------------------------
  always_ff @(posedge clk_i) begin
    if (wf_push) wf_mem[wf_wr] <= dat_i;
    if (rf_push) rf_mem[rf_wr] <= rx_byte;
  end

  // ---------------------------------------------------------------
  // Main sequential logic
  // ---------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      wf_rd   <= 2'd0;
      wf_wr   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_rd   <= 2'd0;
      rf_wr   <= 2'd0;
      rf_cnt  <= 3'd0;
      busy_q  <= 1'b0;
      ecnt_q  <= 4'd0;
      hcnt_q  <= 11'd0;
      sh_q    <= 8'h00;
      rsh_q   <= 8'h00;
      blk_q   <= 2'd0;
      sck_o   <= 1'b0;
    end else begin
      ack_o <= acc;
      if (acc) dat_o <= rd_val;

      if (bus_wr && adr_i == 2'd0) spcr_q <= dat_i;
      if (bus_wr && adr_i == 2'd3) sper_q <= dat_i;

      if (!spe) begin
        // Core disabled: everything cleared, sck low.
        wf_rd  <= 2'd0;
        wf_wr  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_rd  <= 2'd0;
        rf_wr  <= 2'd0;
        rf_cnt <= 3'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        blk_q  <= 2'd0;
        busy_q <= 1'b0;
        ecnt_q <= 4'd0;
        hcnt_q <= 11'd0;
        sck_o  <= 1'b0;
      end else begin
        // FIFO pointers and counts
        wf_wr  <= wf_wr + {1'b0, wf_push};
        wf_rd  <= wf_rd + {1'b0, start};
        wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, start};
        rf_wr  <= rf_wr + {1'b0, rf_push};
        rf_rd  <= rf_rd + {1'b0, rf_pop};
        rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

        // Status flags
        if (bus_wr && adr_i == 2'd1 && dat_i[7]) spif_q <= 1'b0;
        if (blk_done) spif_q <= 1'b1;
        if (bus_wr && adr_i == 2'd1 && dat_i[6]) wcol_q <= 1'b0;
        if (wcol_set) wcol_q <= 1'b1;

        // Interrupt block counter
        if (last_edge) blk_q <= blk_done ? 2'd0 : (blk_q + 2'd1);

        // Transfer engine
        if (!busy_q) begin
          sck_o  <= cpol;
          hcnt_q <= 11'd0;
          ecnt_q <= 4'd0;
          if (start) begin
            busy_q <= 1'b1;
            sh_q   <= wf_mem[wf_rd];
          end
        end else if (edge_now) begin
          hcnt_q <= 11'd0;
          sck_o  <= ~sck_o;
          ecnt_q <= ecnt_q + 4'd1;
          if (last_edge) busy_q <= 1'b0;
          if (trailing) rsh_q <= rx_byte;
          if (!cpha && trailing) sh_q <= sh_q << 1;
          if (cpha && !trailing && (ecnt_q != 4'd0)) sh_q <= sh_q << 1;
        end else begin
          hcnt_q <= hcnt_q + 11'd1;
        end
      end
    end
  end

endmodule
