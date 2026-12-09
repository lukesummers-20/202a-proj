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

  typedef enum logic {ST_IDLE, ST_XFER} state_t;
  state_t st;

  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q;
  logic [7:0]  wf_mem [4];
  logic [1:0]  wf_wp, wf_rp;
  logic [2:0]  wf_cnt;
  logic [7:0]  rf_mem [4];
  logic [1:0]  rf_wp, rf_rp;
  logic [2:0]  rf_cnt;
  logic [3:0]  edge_idx;
  logic [11:0] cnt;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  blk;
  logic [11:0] half;

  logic spe, cpol, cpha;
  logic wf_full, wf_empty, rf_full, rf_empty;
  logic bus_acc, wr_spdr, wcol_set, rd_spdr;
  logic ev, byte_done, pop_wf;
  logic [7:0] wf_head, rx_val;

  assign spe      = spcr_q[6];
  assign cpol     = spcr_q[3];
  assign cpha     = spcr_q[2];
  assign wf_full  = (wf_cnt == 3'd4);
  assign wf_empty = (wf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);

  assign bus_acc  = cyc_i && stb_i && !ack_o;
  assign wr_spdr  = bus_acc && we_i && (adr_i == 2'd2) && spe && !wf_full;
  assign wcol_set = bus_acc && we_i && (adr_i == 2'd2) && spe && wf_full;
  assign rd_spdr  = bus_acc && !we_i && (adr_i == 2'd2) && !rf_empty;

  assign ev        = (st == ST_XFER) && (cnt == 12'd0);
  assign byte_done = spe && ev && (edge_idx == 4'd15);
  assign pop_wf    = spe && !wf_empty && ((st == ST_IDLE) || byte_done);

  assign wf_head = wf_mem[wf_rp];
  assign rx_val  = cpha ? {rxsh[6:0], miso_i} : rxsh;

  always_comb begin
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
      4'b1011: half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      wf_wp  <= 2'd0;
      wf_rp  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_wp  <= 2'd0;
      rf_rp  <= 2'd0;
      rf_cnt <= 3'd0;
      st     <= ST_IDLE;
      edge_idx <= 4'd0;
      cnt    <= 12'd0;
      txsh   <= 8'd0;
      rxsh   <= 8'd0;
      blk    <= 2'd0;
      ack_o  <= 1'b0;
      inta_o <= 1'b0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      dat_o  <= 8'd0;
    end else begin
      // ---------------- bus interface ----------------
      ack_o  <= bus_acc;
      inta_o <= spif_q && spcr_q[7];

      if (bus_acc) begin
        if (!we_i) begin
          case (adr_i)
            2'd0: dat_o <= spcr_q;
            2'd1: dat_o <= {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2: dat_o <= rf_mem[rf_rp];
            2'd3: dat_o <= sper_q;
            default: dat_o <= 8'd0;
          endcase
        end else begin
          case (adr_i)
            2'd0: spcr_q <= dat_i | 8'h10;
            2'd1: begin
              if (dat_i[7]) spif_q <= 1'b0;
              if (dat_i[6]) wcol_q <= 1'b0;
            end
            2'd3: sper_q <= dat_i;
            default: ;
          endcase
        end
      end

      // ---------------- write FIFO ----------------
      if (wr_spdr) begin
        wf_mem[wf_wp] <= dat_i;
        wf_wp <= wf_wp + 2'd1;
      end
      if (pop_wf) wf_rp <= wf_rp + 2'd1;
      if (wr_spdr && !pop_wf)      wf_cnt <= wf_cnt + 3'd1;
      else if (pop_wf && !wr_spdr) wf_cnt <= wf_cnt - 3'd1;

      // ---------------- read FIFO ----------------
      if (byte_done) begin
        rf_mem[rf_wp] <= rx_val;
        rf_wp <= rf_wp + 2'd1;
      end
      if (rd_spdr) rf_rp <= rf_rp + 2'd1;
      if (byte_done && !rd_spdr)      rf_cnt <= rf_cnt + 3'd1;
      else if (rd_spdr && !byte_done) rf_cnt <= rf_cnt - 3'd1;

      if (wcol_set) wcol_q <= 1'b1;

      // ---------------- SPI core ----------------
      if (!spe) begin
        st       <= ST_IDLE;
        sck_o    <= 1'b0;
        blk      <= 2'd0;
        spif_q   <= 1'b0;
        wcol_q   <= 1'b0;
        wf_wp    <= 2'd0;
        wf_rp    <= 2'd0;
        wf_cnt   <= 3'd0;
        rf_wp    <= 2'd0;
        rf_rp    <= 2'd0;
        rf_cnt   <= 3'd0;
        edge_idx <= 4'd0;
        cnt      <= 12'd0;
      end else begin
        if (st == ST_IDLE) begin
          sck_o <= cpol;
          if (pop_wf) begin
            st       <= ST_XFER;
            txsh     <= wf_head;
            mosi_o   <= wf_head[7];
            edge_idx <= 4'd0;
            cnt      <= half - 12'd1;
          end
        end else begin
          if (cnt != 12'd0) begin
            cnt <= cnt - 12'd1;
          end else begin
            cnt      <= half - 12'd1;
            sck_o    <= ~sck_o;
            edge_idx <= edge_idx + 4'd1;
            if (!edge_idx[0]) begin
              // leading edge
              if (!cpha) rxsh <= {rxsh[6:0], miso_i};
              else       mosi_o <= txsh[7];
            end else begin
              // trailing edge
              txsh <= {txsh[6:0], 1'b0};
              if (!cpha) mosi_o <= txsh[6];
              else       rxsh <= {rxsh[6:0], miso_i};
            end
            if (edge_idx == 4'd15) begin
              if (blk == sper_q[7:6]) begin
                blk    <= 2'd0;
                spif_q <= 1'b1;
              end else begin
                blk <= blk + 2'd1;
              end
              if (pop_wf) begin
                txsh     <= wf_head;
                if (!cpha) mosi_o   <= wf_head[7];
                edge_idx <= 4'd0;
                cnt      <= half - 12'd1;
              end else begin
                st <= ST_IDLE;
              end
            end
          end
        end
      end
    end
  end

endmodule
