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
  logic [7:0]  spcr, sper;
  logic        spif, wcol, ack_r;

  logic [7:0]  wf_mem [0:3];
  logic [1:0]  wf_wp, wf_rp;
  logic [2:0]  wf_cnt;

  logic [7:0]  rf_mem [0:3];
  logic [1:0]  rf_wp, rf_rp;
  logic [2:0]  rf_cnt;

  logic        busy;
  logic [11:0] div;
  logic [11:0] half;
  logic [3:0]  ecnt;
  logic [7:0]  txsr, rxsr;
  logic        sck_r, mosi_r;
  logic [1:0]  blk;

  // ---------------- decode ----------------
  logic spe, cpol, cpha, acc, tick, done;
  logic wf_push, wf_pop, rf_push, rf_pop;
  logic wf_full, wf_empty, rf_full, rf_empty;

  assign spe     = spcr[6];
  assign cpol    = spcr[3];
  assign cpha    = spcr[2];
  assign acc     = cyc_i & stb_i & ~ack_r;
  assign tick    = busy & (div == (half - 12'd1));
  assign done    = tick & (ecnt == 4'd15);

  assign wf_full  = (wf_cnt == 3'd4);
  assign wf_empty = (wf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);

  assign wf_push = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
  assign wf_pop  = ~busy & spe & ~wf_empty;
  assign rf_push = done;
  assign rf_pop  = acc & ~we_i & (adr_i == 2'd2) & ~rf_empty;

  assign inta_o = spif & spcr[7];
  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;
  assign ack_o  = ack_r;

  // ---------------- rate divider ----------------
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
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

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      ack_r   <= 1'b0;
      dat_o   <= 8'h00;
      wf_wp   <= 2'd0;
      wf_rp   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_wp   <= 2'd0;
      rf_rp   <= 2'd0;
      rf_cnt  <= 3'd0;
      busy    <= 1'b0;
      div     <= 12'd0;
      ecnt    <= 4'd0;
      txsr    <= 8'h00;
      rxsr    <= 8'h00;
      sck_r   <= 1'b0;
      mosi_r  <= 1'b0;
      blk     <= 2'd0;
    end else begin
      ack_r <= acc;

      // write FIFO
      if (wf_push) begin
        wf_mem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (wf_pop) wf_rp <= wf_rp + 2'd1;
      if (wf_push & ~wf_pop)      wf_cnt <= wf_cnt + 3'd1;
      else if (~wf_push & wf_pop) wf_cnt <= wf_cnt - 3'd1;

      // read FIFO
      if (rf_push) begin
        rf_mem[rf_wp] <= {rxsr[6:0], miso_i};
        rf_wp <= rf_wp + 2'd1;
      end
      if (rf_pop) rf_rp <= rf_rp + 2'd1;
      if (rf_push & ~rf_pop)      rf_cnt <= rf_cnt + 3'd1;
      else if (~rf_push & rf_pop) rf_cnt <= rf_cnt - 3'd1;

      // bus access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_o <= spcr;
            2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2: dat_o <= rf_mem[rf_rp];
            2'd3: dat_o <= sper;
          endcase
        end
      end
      if (acc & we_i & (adr_i == 2'd2) & spe & wf_full) wcol <= 1'b1;

      // transfer engine
      if (!spe) begin
        busy   <= 1'b0;
        div    <= 12'd0;
        ecnt   <= 4'd0;
        sck_r  <= 1'b0;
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
        sck_r <= cpol;
        if (wf_pop) begin
          busy <= 1'b1;
          ecnt <= 4'd0;
          div  <= 12'd0;
          txsr <= cpha ? wf_mem[wf_rp] : {wf_mem[wf_rp][6:0], 1'b0};
          if (!cpha) mosi_r <= wf_mem[wf_rp][7];
        end
      end else begin
        if (tick) begin
          div   <= 12'd0;
          sck_r <= ~sck_r;
          ecnt  <= ecnt + 4'd1;
          if (!ecnt[0]) begin
            // leading edge
            if (cpha) begin
              mosi_r <= txsr[7];
              txsr   <= txsr << 1;
            end
          end else begin
            // trailing edge
            rxsr <= {rxsr[6:0], miso_i};
            if (!cpha && (ecnt != 4'd15)) begin
              mosi_r <= txsr[7];
              txsr   <= txsr << 1;
            end
            if (ecnt == 4'd15) busy <= 1'b0;
          end
          if (done) begin
            if (blk == sper[7:6]) begin
              spif <= 1'b1;
              blk  <= 2'd0;
            end else begin
              blk <= blk + 2'd1;
            end
          end
        end else begin
          div <= div + 12'd1;
        end
      end
    end
  end

endmodule
