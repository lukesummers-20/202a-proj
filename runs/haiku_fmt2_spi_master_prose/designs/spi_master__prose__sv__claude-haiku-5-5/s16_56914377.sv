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

  typedef enum logic [0:0] {S_IDLE = 1'b0, S_XFER = 1'b1} state_t;
  state_t state;

  logic [7:0]  spcr, sper;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic [7:0]  tx_sh, rx_sh;
  logic [3:0]  edge_idx;
  logic [11:0] hcnt;
  logic [1:0]  blk_cnt;
  logic        spif, wcol;

  logic        spe, cpol, cpha;
  logic [3:0]  rc;
  logic [1:0]  icnt;
  logic [11:0] half;
  logic        wfull, wempty, rfull, rempty;
  logic        bus_acc, wr_push, wr_pop, rd_pop, rd_push, tick, upd, complete;

  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    rc   = {sper[1:0], spcr[1:0]};
    icnt = sper[7:6];
    case (rc)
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
    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);
    bus_acc = cyc_i & stb_i & ~ack_o;
    wr_push = bus_acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wr_pop  = (state == S_IDLE) & spe & ~wempty;
    rd_pop  = bus_acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    tick    = (state == S_XFER) & (hcnt == half - 12'd1);
    rd_push = tick & (edge_idx == 4'd15);
    complete = rd_push;
    upd     = cpha ? ~edge_idx[0] : edge_idx[0];
  end

  always_comb begin
    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr     <= 8'h10;
      sper     <= 8'h00;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      sck_o    <= 1'b0;
      mosi_o   <= 1'b0;
      state    <= S_IDLE;
      wwp      <= 2'd0;
      wrp      <= 2'd0;
      rwp      <= 2'd0;
      rrp      <= 2'd0;
      wcnt     <= 3'd0;
      rcnt     <= 3'd0;
      tx_sh    <= 8'h00;
      rx_sh    <= 8'h00;
      edge_idx <= 4'd0;
      hcnt     <= 12'd0;
      blk_cnt  <= 2'd0;
      spif     <= 1'b0;
      wcol     <= 1'b0;
    end else begin
      ack_o <= bus_acc;

      // Bus register accesses
      if (bus_acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd2: begin
              if (spe && wfull) wcol <= 1'b1;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_o <= spcr;
            2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2: dat_o <= rmem[rrp];
            2'd3: dat_o <= sper;
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // Write FIFO
      if (wr_push) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (wr_pop) wrp <= wrp + 2'd1;
      if (wr_push && !wr_pop)      wcnt <= wcnt + 3'd1;
      else if (wr_pop && !wr_push) wcnt <= wcnt - 3'd1;

      // Read FIFO
      if (rd_push) begin
        rmem[rwp] <= {rx_sh[6:0], miso_i};
        rwp <= rwp + 2'd1;
      end
      if (rd_pop) rrp <= rrp + 2'd1;
      if (rd_push && !rd_pop)      rcnt <= rcnt + 3'd1;
      else if (rd_pop && !rd_push) rcnt <= rcnt - 3'd1;

      // Transfer engine
      if (state == S_IDLE) begin
        sck_o <= cpol;
        if (wr_pop) begin
          state    <= S_XFER;
          edge_idx <= 4'd0;
          hcnt     <= 12'd0;
          if (cpha) begin
            tx_sh <= wmem[wrp];
          end else begin
            mosi_o <= wmem[wrp][7];
            tx_sh  <= {wmem[wrp][6:0], 1'b0};
          end
        end
      end else begin
        if (tick) begin
          sck_o    <= ~sck_o;
          hcnt     <= 12'd0;
          edge_idx <= edge_idx + 4'd1;
          if (edge_idx[0]) rx_sh <= {rx_sh[6:0], miso_i};
          if (upd) begin
            mosi_o <= tx_sh[7];
            tx_sh  <= {tx_sh[6:0], 1'b0};
          end
          if (edge_idx == 4'd15) state <= S_IDLE;
        end else begin
          hcnt <= hcnt + 12'd1;
        end
      end

      // Block counter / SPIF (set wins over bus clear)
      if (complete) begin
        if (blk_cnt == icnt) begin
          spif    <= 1'b1;
          blk_cnt <= 2'd0;
        end else begin
          blk_cnt <= blk_cnt + 2'd1;
        end
      end

      // Disable: flush everything (last assignments win)
      if (!spe) begin
        state    <= S_IDLE;
        sck_o    <= 1'b0;
        wwp      <= 2'd0;
        wrp      <= 2'd0;
        rwp      <= 2'd0;
        rrp      <= 2'd0;
        wcnt     <= 3'd0;
        rcnt     <= 3'd0;
        edge_idx <= 4'd0;
        hcnt     <= 12'd0;
        blk_cnt  <= 2'd0;
        spif     <= 1'b0;
        wcol     <= 1'b0;
      end
    end
  end

endmodule
