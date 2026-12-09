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

  // ---------------- registers and state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wf_mem [0:3];
  logic [1:0]  wf_wp, wf_rp;
  logic [2:0]  wf_cnt;
  logic [7:0]  rf_mem [0:3];
  logic [1:0]  rf_wp, rf_rp;
  logic [2:0]  rf_cnt;
  logic        busy;
  logic [3:0]  e;
  logic [10:0] hcnt;
  logic [10:0] half_m1;
  logic [7:0]  tx_sh, rx_sh;
  logic [1:0]  blk;
  logic        sck_q;

  logic spe, cpol, cpha;
  logic [1:0] icnt;
  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign icnt = sper[7:6];

  assign sck_o  = spe & sck_q;
  assign inta_o = spif & spcr[7];

  // ---------------- combinational helpers ----------------
  logic       acc, wr, rd;
  logic       wf_push, wf_pop, wcol_set;
  logic       tick, done;
  logic       rf_push, rf_pop;
  logic [7:0] rx_byte;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_o;
    wr       = acc & we_i;
    rd       = acc & ~we_i;
    wf_push  = wr & (adr_i == 2'd2) & spe & (wf_cnt != 3'd4);
    wcol_set = wr & (adr_i == 2'd2) & spe & (wf_cnt == 3'd4);
    wf_pop   = ~busy & spe & (wf_cnt != 3'd0);
    tick     = busy & (hcnt == half_m1);
    done     = tick & (e == 4'd15);
    rf_push  = done & spe;
    rf_pop   = rd & (adr_i == 2'd2) & (rf_cnt != 3'd0);
    rx_byte  = {rx_sh[6:0], miso_i};
  end

  // half period (in clk cycles) minus one, from rate code {ESPR, SPR}
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'b0000: half_m1 = 11'd0;
      4'b0001: half_m1 = 11'd1;
      4'b0010: half_m1 = 11'd3;
      4'b0011: half_m1 = 11'd15;
      4'b0100: half_m1 = 11'd31;
      4'b0101: half_m1 = 11'd7;
      4'b0110: half_m1 = 11'd63;
      4'b0111: half_m1 = 11'd127;
      4'b1000: half_m1 = 11'd255;
      4'b1001: half_m1 = 11'd511;
      4'b1010: half_m1 = 11'd1023;
      4'b1011: half_m1 = 11'd2047;
      default: half_m1 = 11'd0;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      ack_o  <= 1'b0;
      spcr   <= 8'h10;
      sper   <= 8'h00;
      dat_o  <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      wf_wp  <= 2'd0;
      wf_rp  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_wp  <= 2'd0;
      rf_rp  <= 2'd0;
      rf_cnt <= 3'd0;
      busy   <= 1'b0;
      e      <= 4'd0;
      hcnt   <= 11'd0;
      tx_sh  <= 8'h00;
      rx_sh  <= 8'h00;
      blk    <= 2'd0;
      sck_q  <= 1'b0;
      mosi_o <= 1'b0;
    end else begin
      // ---------- bus interface ----------
      ack_o <= cyc_i & stb_i & ~ack_o;

      if (acc) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, (wf_cnt == 3'd4), (wf_cnt == 3'd0),
                          (rf_cnt == 3'd4), (rf_cnt == 3'd0)};
          2'd2: dat_o <= rf_mem[rf_rp];
          2'd3: dat_o <= sper;
        endcase
      end

      if (wr) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      if (wcol_set) wcol <= 1'b1;

      // ---------- write FIFO ----------
      if (wf_push) begin
        wf_mem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (wf_pop) wf_rp <= wf_rp + 2'd1;
      wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

      // ---------- read FIFO ----------
      if (rf_push) begin
        rf_mem[rf_wp] <= rx_byte;
        rf_wp <= rf_wp + 2'd1;
      end
      if (rf_pop) rf_rp <= rf_rp + 2'd1;
      rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

      // ---------- SPI core ----------
      if (!spe) begin
        busy   <= 1'b0;
        sck_q  <= cpol;
        hcnt   <= 11'd0;
        e      <= 4'd0;
        blk    <= 2'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
        rf_cnt <= 3'd0;
      end else if (!busy) begin
        sck_q <= cpol;
        if (wf_cnt != 3'd0) begin
          busy <= 1'b1;
          hcnt <= 11'd0;
          e    <= 4'd0;
          if (cpha) begin
            tx_sh <= wf_mem[wf_rp];
          end else begin
            tx_sh  <= wf_mem[wf_rp] << 1;
            mosi_o <= wf_mem[wf_rp][7];
          end
        end
      end else if (tick) begin
        hcnt  <= 11'd0;
        sck_q <= ~sck_q;
        e     <= e + 4'd1;
        if (e[0]) rx_sh <= rx_byte;
        if (e[0] ^ cpha) begin
          mosi_o <= tx_sh[7];
          tx_sh  <= tx_sh << 1;
        end
        if (done) begin
          busy <= 1'b0;
          if (blk == icnt) begin
            spif <= 1'b1;
            blk  <= 2'd0;
          end else begin
            blk <= blk + 2'd1;
          end
        end
      end else begin
        hcnt <= hcnt + 11'd1;
      end
    end
  end

endmodule
