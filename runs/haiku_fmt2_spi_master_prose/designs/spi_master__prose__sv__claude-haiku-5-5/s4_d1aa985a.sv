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

  typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;
  state_t state;

  logic [7:0] spcr, sper;
  logic       spif, wcol;
  logic [7:0] wf_mem [0:3];
  logic [7:0] rf_mem [0:3];
  logic [1:0] wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0] wf_cnt, rf_cnt;
  logic [7:0] txs, rxs;
  logic       mosi_r, sck_r;
  logic [3:0] edge_cnt;
  logic [11:0] hcnt, half;
  logic [1:0] blk_cnt;
  logic       ack_r, inta_r;
  logic [7:0] dat_r;

  logic       spe, cpol, cpha;
  logic [3:0] rate;
  logic       acc, wf_full, wf_empty, rf_full, rf_empty;
  logic       wf_push, wf_pop, rf_push, rf_pop, wcol_set;
  logic [7:0] rx_byte;
  logic       last_edge;

  assign spe      = spcr[6];
  assign cpol     = spcr[3];
  assign cpha     = spcr[2];
  assign rate     = {sper[1:0], spcr[1:0]};
  assign acc      = cyc_i & stb_i & ~ack_r;
  assign wf_full  = (wf_cnt == 3'd4);
  assign wf_empty = (wf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);

  assign wf_push  = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
  assign wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wf_full;
  assign wf_pop   = (state == S_IDLE) & spe & ~wf_empty;
  assign last_edge = (state == S_BUSY) & (hcnt == 12'd0) & (edge_cnt == 4'd15);
  assign rf_push  = last_edge;
  assign rf_pop   = acc & ~we_i & (adr_i == 2'd2) & ~rf_empty;
  assign rx_byte  = {rxs[6:0], miso_i};

  always_comb begin
    case (rate)
      4'd0:    half = 12'd1;
      4'd1:    half = 12'd2;
      4'd2:    half = 12'd4;
      4'd3:    half = 12'd16;
      4'd4:    half = 12'd32;
      4'd5:    half = 12'd8;
      4'd6:    half = 12'd64;
      4'd7:    half = 12'd128;
      4'd8:    half = 12'd256;
      4'd9:    half = 12'd512;
      4'd10:   half = 12'd1024;
      4'd11:   half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  assign dat_o  = dat_r;
  assign ack_o  = ack_r;
  assign inta_o = inta_r;
  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr     <= 8'h10;
      sper     <= 8'h00;
      spif     <= 1'b0;
      wcol     <= 1'b0;
      wf_wp    <= 2'd0;
      wf_rp    <= 2'd0;
      rf_wp    <= 2'd0;
      rf_rp    <= 2'd0;
      wf_cnt   <= 3'd0;
      rf_cnt   <= 3'd0;
      txs      <= 8'd0;
      rxs      <= 8'd0;
      mosi_r   <= 1'b0;
      sck_r    <= 1'b0;
      edge_cnt <= 4'd0;
      hcnt     <= 12'd0;
      blk_cnt  <= 2'd0;
      state    <= S_IDLE;
      ack_r    <= 1'b0;
      inta_r   <= 1'b0;
      dat_r    <= 8'd0;
    end else begin
      ack_r  <= acc;
      inta_r <= spif & spcr[7];

      // Bus access handling
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= dat_i;
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_r <= {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1: dat_r <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2: dat_r <= rf_mem[rf_rp];
            2'd3: dat_r <= sper;
            default: dat_r <= 8'd0;
          endcase
        end
      end

      // Write FIFO and WCOL
      if (wcol_set) wcol <= 1'b1;
      if (wf_push) begin
        wf_mem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (wf_pop) wf_rp <= wf_rp + 2'd1;
      case ({wf_push, wf_pop})
        2'b10:   wf_cnt <= wf_cnt + 3'd1;
        2'b01:   wf_cnt <= wf_cnt - 3'd1;
        default: ;
      endcase

      // Read FIFO
      if (rf_push) begin
        rf_mem[rf_wp] <= rx_byte;
        rf_wp <= rf_wp + 2'd1;
      end
      if (rf_pop) rf_rp <= rf_rp + 2'd1;
      case ({rf_push, rf_pop})
        2'b10:   rf_cnt <= rf_cnt + 3'd1;
        2'b01:   rf_cnt <= rf_cnt - 3'd1;
        default: ;
      endcase

      // Transfer engine
      if (state == S_IDLE) begin
        sck_r <= cpol;
        if (wf_pop) begin
          state    <= S_BUSY;
          txs      <= wf_mem[wf_rp];
          mosi_r   <= wf_mem[wf_rp][7];
          edge_cnt <= 4'd0;
          hcnt     <= half - 12'd1;
        end
      end else if (hcnt == 12'd0) begin
        sck_r    <= ~sck_r;
        hcnt     <= half - 12'd1;
        edge_cnt <= edge_cnt + 4'd1;
        if (!edge_cnt[0]) begin
          // leading edge
          if (cpha) mosi_r <= txs[7];
        end else begin
          // trailing edge: sample miso
          rxs <= rx_byte;
          if (edge_cnt != 4'd15) begin
            txs <= {txs[6:0], 1'b0};
            if (!cpha) mosi_r <= txs[6];
          end else begin
            state <= S_IDLE;
            if (blk_cnt == sper[7:6]) begin
              blk_cnt <= 2'd0;
              spif    <= 1'b1;
            end else begin
              blk_cnt <= blk_cnt + 2'd1;
            end
          end
        end
      end else begin
        hcnt <= hcnt - 12'd1;
      end

      // Disabled core: clear everything (overrides above)
      if (!spe) begin
        sck_r   <= 1'b0;
        state   <= S_IDLE;
        spif    <= 1'b0;
        wcol    <= 1'b0;
        wf_wp   <= 2'd0;
        wf_rp   <= 2'd0;
        wf_cnt  <= 3'd0;
        rf_wp   <= 2'd0;
        rf_rp   <= 2'd0;
        rf_cnt  <= 3'd0;
        blk_cnt <= 2'd0;
      end
    end
  end

endmodule
