module spi_master_inner (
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
  logic [7:0]  spcr_q;      // bit 4 (MSTR) stored as 0, always read as 1
  logic [7:0]  sper_q;
  logic [7:0]  wf_mem [4];
  logic [7:0]  rf_mem [4];
  logic [1:0]  wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0]  wf_cnt, rf_cnt;
  logic        busy;
  logic [3:0]  tn;          // toggles done in current byte (0..15)
  logic [11:0] hc;          // clk count within half period
  logic [7:0]  tx_byte;
  logic [7:0]  rx_sh;
  logic [1:0]  tcnt;        // transfers counted toward SPIF block
  logic        spif;
  logic        wcol;
  logic        sck_q;
  logic        mosi_q;

  // ---------------- combinational decode ----------------
  logic        acc, rd_acc, wr_acc;
  logic        wr_spcr, wr_spsr, wr_spdr, wr_sper;
  logic [7:0]  spcr_n;
  logic        spe_n, cpol, cpha;
  logic [11:0] half;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic        tog_ev, last_tog, start_ok;
  logic        wf_push, wf_pop, wcol_set;
  logic        rf_push, rf_pop;
  logic [7:0]  rx_next;

  always_comb begin
    acc     = cyc_i & stb_i & ~ack_o;
    wr_acc  = acc & we_i;
    rd_acc  = acc & ~we_i;
    wr_spcr = wr_acc & (adr_i == 2'd0);
    wr_spsr = wr_acc & (adr_i == 2'd1);
    wr_spdr = wr_acc & (adr_i == 2'd2);
    wr_sper = wr_acc & (adr_i == 2'd3);

    spcr_n  = wr_spcr ? {dat_i[7:5], 1'b0, dat_i[3:0]} : spcr_q;
    spe_n   = spcr_n[6];
    cpol    = spcr_q[3];
    cpha    = spcr_q[2];

    case ({sper_q[1:0], spcr_q[1:0]})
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
      default: half = 12'd2048;
    endcase

    wf_full  = (wf_cnt == 3'd4);
    wf_empty = (wf_cnt == 3'd0);
    rf_full  = (rf_cnt == 3'd4);
    rf_empty = (rf_cnt == 3'd0);

    tog_ev   = spe_n & busy & (hc == (half - 12'd1));
    last_tog = tog_ev & (tn == 4'd15);
    start_ok = spe_n & ~wf_empty & (~busy | last_tog);

    wf_push  = wr_spdr & spe_n & ~wf_full;
    wcol_set = wr_spdr & spe_n & wf_full;
    wf_pop   = start_ok;

    rf_push  = last_tog & ~rf_full;
    rf_pop   = rd_acc & (adr_i == 2'd2) & ~rf_empty;
    rx_next  = {rx_sh[6:0], miso_i};
  end

  // ---------------- FIFO memories (no reset needed) ----------------
  always_ff @(posedge clk_i) begin
    if (wf_push) wf_mem[wf_wp] <= dat_i;
    if (rf_push) rf_mem[rf_wp] <= rx_next;
  end

  // ---------------- main sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h00;
      sper_q  <= 8'h00;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      busy    <= 1'b0;
      tn      <= 4'd0;
      hc      <= 12'd0;
      tcnt    <= 2'd0;
      tx_byte <= 8'h00;
      rx_sh   <= 8'h00;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
      wf_wp   <= 2'd0;
      wf_rp   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_wp   <= 2'd0;
      rf_rp   <= 2'd0;
      rf_cnt  <= 3'd0;
    end else begin
      // bus acknowledge: one cycle per access
      ack_o <= acc;

      // read data
      if (rd_acc) begin
        case (adr_i)
          2'd0: dat_o <= {spcr_q[7:5], 1'b1, spcr_q[3:0]};
          2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
          2'd2: dat_o <= rf_empty ? 8'h00 : rf_mem[rf_rp];
          default: dat_o <= sper_q;
        endcase
      end

      // control registers
      spcr_q <= spcr_n;
      if (wr_sper) sper_q <= dat_i;

      // flags
      if (!spe_n) begin
        spif <= 1'b0;
        wcol <= 1'b0;
        tcnt <= 2'd0;
      end else begin
        if (last_tog && (tcnt == sper_q[7:6]))
          spif <= 1'b1;
        else if (wr_spsr && dat_i[7])
          spif <= 1'b0;

        if (wcol_set)
          wcol <= 1'b1;
        else if (wr_spsr && dat_i[6])
          wcol <= 1'b0;

        if (last_tog)
          tcnt <= (tcnt == sper_q[7:6]) ? 2'd0 : tcnt + 2'd1;
      end

      // transfer engine and FIFO pointers
      if (!spe_n) begin
        busy   <= 1'b0;
        sck_q  <= 1'b0;
        tn     <= 4'd0;
        hc     <= 12'd0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
        rf_cnt <= 3'd0;
      end else begin
        // sck idle level / toggling
        if (tog_ev)
          sck_q <= ~sck_q;
        else if (!busy)
          sck_q <= cpol;

        if (start_ok) begin
          busy    <= 1'b1;
          tn      <= 4'd0;
          hc      <= 12'd0;
          tx_byte <= wf_mem[wf_rp];
          mosi_q  <= wf_mem[wf_rp][7];
        end else if (tog_ev) begin
          hc <= 12'd0;
          tn <= tn + 4'd1;
          if (last_tog) busy <= 1'b0;
          // CPHA=1: put bit on mosi at leading edge
          if (!tn[0] && cpha)
            mosi_q <= tx_byte[3'd7 - tn[3:1]];
          // CPHA=0: put next bit on mosi at trailing edge
          if (tn[0] && !cpha && (tn != 4'd15))
            mosi_q <= tx_byte[3'd6 - tn[3:1]];
        end else if (busy) begin
          hc <= hc + 12'd1;
        end

        if (tog_ev && tn[0])
          rx_sh <= rx_next;

        // write FIFO
        if (wf_push) wf_wp <= wf_wp + 2'd1;
        if (wf_pop)  wf_rp <= wf_rp + 2'd1;
        wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

        // read FIFO
        if (rf_push) rf_wp <= rf_wp + 2'd1;
        if (rf_pop)  rf_rp <= rf_rp + 2'd1;
        rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};
      end
    end
  end

  // ---------------- outputs ----------------
  always_comb begin
    sck_o  = sck_q;
    mosi_o = mosi_q;
    inta_o = spif & spcr_q[7];
  end

endmodule

module spi_master (input logic clk_i, input logic rst_i, input logic cyc_i, input logic stb_i, input logic [1:0] adr_i,
 input logic we_i, input logic [7:0] dat_i, output logic [7:0] dat_o, output logic ack_o, output logic inta_o,
 output logic sck_o, output logic mosi_o, input logic miso_i);
 logic mosi_int; logic sck_d, mosi_d, hold_r, held_r;
 spi_master_inner u(.clk_i,.rst_i,.cyc_i,.stb_i,.adr_i,.we_i,.dat_i,.dat_o,.ack_o,.inta_o,.sck_o,.mosi_o(mosi_int),.miso_i);
 wire cpha = u.spcr_q[2]; wire cpol = u.spcr_q[3];
 wire trailing_now = (sck_o==cpol) && (sck_d!=cpol);
 wire held = trailing_now ? mosi_d : held_r;
 assign mosi_o = (cpha && (trailing_now || (hold_r && sck_o==cpol))) ? held : mosi_int;
 always_ff @(posedge clk_i or negedge rst_i) if (!rst_i) begin sck_d<=0; mosi_d<=0; hold_r<=0; held_r<=0; end else begin
   sck_d<=sck_o; mosi_d<=mosi_o; held_r<=held;
   if (sck_o!=cpol) hold_r<=0; else if (trailing_now) hold_r<=1; end
endmodule
