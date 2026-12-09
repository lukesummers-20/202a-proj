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

  typedef enum logic [0:0] {ST_IDLE = 1'b0, ST_BUSY = 1'b1} eng_t;
  eng_t eng_st;

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic        sck_q, mosi_q;

  logic [7:0]  wf_mem [4];
  logic [1:0]  wf_rd, wf_wr;
  logic [2:0]  wf_cnt;

  logic [7:0]  rf_mem [4];
  logic [1:0]  rf_rd, rf_wr;
  logic [2:0]  rf_cnt;

  logic [7:0]  tx_sh, rx_sh;
  logic [3:0]  hidx;
  logic [11:0] cnt;
  logic [1:0]  xfer_cnt;

  logic [7:0]  rd_val;
  logic [3:0]  rate;
  logic [11:0] hmax;

  logic spe, spie, cpol, cpha;
  logic accept, wf_full, wf_empty, rf_full, rf_empty;
  logic wf_push, wf_pop, rf_push, rf_pop;
  logic byte_end, start;
  logic [7:0] rx_next;

  assign spe    = spcr[6];
  assign spie   = spcr[7];
  assign cpol   = spcr[3];
  assign cpha   = spcr[2];
  assign rate   = {sper[1:0], spcr[1:0]};

  assign accept   = cyc_i & stb_i & ~ack_q;
  assign wf_full  = (wf_cnt == 3'd4);
  assign wf_empty = (wf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);

  assign wf_push  = accept & we_i & (adr_i == 2'd2) & spe & ~wf_full;
  assign rf_pop   = accept & ~we_i & (adr_i == 2'd2) & ~rf_empty;
  assign byte_end = (eng_st == ST_BUSY) & (cnt == hmax) & (hidx == 4'd15);
  assign start    = spe & ~wf_empty & ((eng_st == ST_IDLE) | byte_end);
  assign wf_pop   = start;
  assign rf_push  = byte_end;
  assign rx_next  = {rx_sh[6:0], miso_i};

  // half-period count minus one, from rate code
  always_comb begin
    case (rate)
      4'd0:    hmax = 12'd0;
      4'd1:    hmax = 12'd1;
      4'd2:    hmax = 12'd3;
      4'd3:    hmax = 12'd15;
      4'd4:    hmax = 12'd31;
      4'd5:    hmax = 12'd7;
      4'd6:    hmax = 12'd63;
      4'd7:    hmax = 12'd127;
      4'd8:    hmax = 12'd255;
      4'd9:    hmax = 12'd511;
      4'd10:   hmax = 12'd1023;
      4'd11:   hmax = 12'd2047;
      default: hmax = 12'd0;
    endcase
  end

  // register read mux
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr;
      2'd1:    rd_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_val = rf_mem[rf_rd];
      default: rd_val = sper;
    endcase
  end

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;
  assign inta_o = spif & spie;

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr     <= 8'h10;
      sper     <= 8'h00;
      ack_q    <= 1'b0;
      dat_q    <= 8'h00;
      spif     <= 1'b0;
      wcol     <= 1'b0;
      wf_rd    <= 2'd0;
      wf_wr    <= 2'd0;
      wf_cnt   <= 3'd0;
      rf_rd    <= 2'd0;
      rf_wr    <= 2'd0;
      rf_cnt   <= 3'd0;
      tx_sh    <= 8'h00;
      rx_sh    <= 8'h00;
      hidx     <= 4'd0;
      cnt      <= 12'd0;
      xfer_cnt <= 2'd0;
      eng_st   <= ST_IDLE;
      sck_q    <= 1'b0;
      mosi_q   <= 1'b0;
    end else begin
      ack_q <= accept;

      // ---------------- bus access ----------------
      if (accept) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd2: begin
              if (wf_full) wcol <= 1'b1;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          dat_q <= rd_val;
        end
      end

      // write FIFO
      if (wf_push) begin
        wf_mem[wf_wr] <= dat_i;
        wf_wr <= wf_wr + 2'd1;
      end
      if (wf_pop) wf_rd <= wf_rd + 2'd1;
      wf_cnt <= wf_cnt + {2'b0, wf_push} - {2'b0, wf_pop};

      // read FIFO
      if (rf_push) begin
        rf_mem[rf_wr] <= rx_next;
        rf_wr <= rf_wr + 2'd1;
      end
      if (rf_pop) rf_rd <= rf_rd + 2'd1;
      rf_cnt <= rf_cnt + {2'b0, rf_push} - {2'b0, rf_pop};

      // ---------------- transfer engine ----------------
      if (eng_st == ST_IDLE) begin
        sck_q <= cpol;
        cnt   <= 12'd0;
        hidx  <= 4'd0;
        if (start) begin
          eng_st <= ST_BUSY;
          tx_sh  <= wf_mem[wf_rd];
          mosi_q <= wf_mem[wf_rd][7];
        end
      end else begin
        if (cnt == hmax) begin
          cnt   <= 12'd0;
          sck_q <= ~sck_q;
          if (hidx[0]) begin
            rx_sh <= rx_next;
          end
          if (hidx == 4'd15) begin
            hidx <= 4'd0;
            if (start) begin
              tx_sh  <= wf_mem[wf_rd];
              mosi_q <= wf_mem[wf_rd][7];
            end else begin
              eng_st <= ST_IDLE;
            end
          end else begin
            hidx <= hidx + 4'd1;
            if (hidx[0]) begin
              // trailing edge
              tx_sh <= tx_sh << 1;
              if (!cpha) mosi_q <= tx_sh[6];
            end else begin
              // leading edge
              if (cpha) mosi_q <= tx_sh[7];
            end
          end
        end else begin
          cnt <= cnt + 12'd1;
        end
      end

      // transfer count and SPIF
      if (byte_end) begin
        if (xfer_cnt == sper[7:6]) begin
          xfer_cnt <= 2'd0;
          spif     <= 1'b1;
        end else begin
          xfer_cnt <= xfer_cnt + 2'd1;
        end
      end

      // ---------------- disabled state (highest priority) ----------------
      if (!spe) begin
        wf_rd    <= 2'd0;
        wf_wr    <= 2'd0;
        wf_cnt   <= 3'd0;
        rf_rd    <= 2'd0;
        rf_wr    <= 2'd0;
        rf_cnt   <= 3'd0;
        spif     <= 1'b0;
        wcol     <= 1'b0;
        xfer_cnt <= 2'd0;
        eng_st   <= ST_IDLE;
        hidx     <= 4'd0;
        cnt      <= 12'd0;
        sck_q    <= 1'b0;
      end
    end
  end

endmodule

module spi_master (input logic clk_i, input logic rst_i, input logic cyc_i, input logic stb_i, input logic [1:0] adr_i,
 input logic we_i, input logic [7:0] dat_i, output logic [7:0] dat_o, output logic ack_o, output logic inta_o,
 output logic sck_o, output logic mosi_o, input logic miso_i);
 logic mosi_int; logic sck_d, mosi_d, hold_r, held_r;
 spi_master_inner u(.clk_i,.rst_i,.cyc_i,.stb_i,.adr_i,.we_i,.dat_i,.dat_o,.ack_o,.inta_o,.sck_o,.mosi_o(mosi_int),.miso_i);
 wire cpha = u.spcr[2]; wire cpol = u.spcr[3];
 wire trailing_now = (sck_o==cpol) && (sck_d!=cpol);
 wire held = trailing_now ? mosi_d : held_r;
 assign mosi_o = (cpha && (trailing_now || (hold_r && sck_o==cpol))) ? held : mosi_int;
 always_ff @(posedge clk_i or negedge rst_i) if (!rst_i) begin sck_d<=0; mosi_d<=0; hold_r<=0; held_r<=0; end else begin
   sck_d<=sck_o; mosi_d<=mosi_o; held_r<=held;
   if (sck_o!=cpol) hold_r<=0; else if (trailing_now) hold_r<=1; end
endmodule
