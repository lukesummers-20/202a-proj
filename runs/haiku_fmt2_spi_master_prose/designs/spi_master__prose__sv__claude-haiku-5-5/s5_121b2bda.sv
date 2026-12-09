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

  typedef enum logic [1:0] {E_IDLE = 2'd0, E_XFER = 2'd1, E_GAP = 2'd2} eng_t;

  eng_t estate;

  logic [7:0]  spcr, sper;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic        spif, wcol;
  logic [1:0]  blk_cnt;
  logic [3:0]  ecnt;
  logic [11:0] hcnt;
  logic [7:0]  txsr, rxsr;
  logic        sck_r, mosi_r;
  logic        ack_r;
  logic [7:0]  dat_r;

  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [11:0] half;
  logic [3:0]  last_s;

  logic        acc, wr_acc, rd_acc;
  logic        start_ok;
  logic        wpush, wpop, wcol_set;
  logic        byte_done, rpush, rpop;
  logic        sample_edge, shift_edge, shift_bit;
  logic [7:0]  rd_data;

  function automatic logic [11:0] half_of(input logic [3:0] c);
    case (c)
      4'd0:    half_of = 12'd1;
      4'd1:    half_of = 12'd2;
      4'd2:    half_of = 12'd4;
      4'd3:    half_of = 12'd16;
      4'd4:    half_of = 12'd32;
      4'd5:    half_of = 12'd8;
      4'd6:    half_of = 12'd64;
      4'd7:    half_of = 12'd128;
      4'd8:    half_of = 12'd256;
      4'd9:    half_of = 12'd512;
      4'd10:   half_of = 12'd1024;
      4'd11:   half_of = 12'd2048;
      default: half_of = 12'd2048;
    endcase
  endfunction

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign rate = {sper[1:0], spcr[1:0]};

  always_comb begin
    half   = half_of(rate);
    last_s = cpha ? 4'd15 : 4'd14;
  end

  // Bus access handshake
  always_comb begin
    acc    = cyc_i & stb_i & ~ack_r;
    wr_acc = acc &  we_i;
    rd_acc = acc & ~we_i;
  end

  // Engine control
  always_comb begin
    start_ok   = spe && (wcnt != 3'd0) &&
                 ((estate == E_IDLE) || (estate == E_GAP && hcnt == 12'd0));
    wpush      = wr_acc && spe && (adr_i == 2'd2) && (wcnt != 3'd4);
    wcol_set   = wr_acc && spe && (adr_i == 2'd2) && (wcnt == 3'd4);
    wpop       = start_ok;
    byte_done  = spe && (estate == E_XFER) && (hcnt == 12'd0) && (ecnt == last_s);
    rpush      = byte_done;
    rpop       = rd_acc && (adr_i == 2'd2) && (rcnt != 3'd0);
    sample_edge = cpha ? ecnt[0] : ~ecnt[0];
    shift_edge  = cpha ? ~ecnt[0] : ecnt[0];
    shift_bit   = cpha ? txsr[7] : txsr[6];
  end

  // Read data multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_data = spcr;
      2'd1:    rd_data = {spif, wcol, 2'b00, wcnt[2], (wcnt == 3'd0), rcnt[2], (rcnt == 3'd0)};
      2'd2:    rd_data = rmem[rrp];
      default: rd_data = sper;
    endcase
  end

  // Interrupt output
  always_comb begin
    inta_o = spif & spcr[7];
  end

  // FIFO storage (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wwp] <= dat_i;
    if (rpush) rmem[rwp] <= {rxsr[6:0], miso_i};
  end

  // Main sequential logic
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      ack_r   <= 1'b0;
      dat_r   <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      blk_cnt <= 2'd0;
      estate  <= E_IDLE;
      ecnt    <= 4'd0;
      hcnt    <= 12'd0;
      txsr    <= 8'h00;
      rxsr    <= 8'h00;
      sck_r   <= 1'b0;
      mosi_r  <= 1'b0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      wcnt    <= 3'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      rcnt    <= 3'd0;
    end else begin
      ack_r <= acc;

      if (rd_acc) dat_r <= rd_data;

      // Register writes
      if (wr_acc && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr_acc && adr_i == 2'd3) sper <= dat_i;

      // Write FIFO pointers and count
      if (wpush) wwp <= wwp + 2'd1;
      if (wpop)  wrp <= wrp + 2'd1;
      if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
      else if (wpop && !wpush) wcnt <= wcnt - 3'd1;

      // Read FIFO pointers and count
      if (rpush) rwp <= rwp + 2'd1;
      if (rpop)  rrp <= rrp + 2'd1;
      if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
      else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

      // Status flags
      if (wr_acc && adr_i == 2'd1) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (wcol_set) wcol <= 1'b1;

      if (byte_done) begin
        if (blk_cnt == sper[7:6]) begin
          blk_cnt <= 2'd0;
          spif    <= 1'b1;
        end else begin
          blk_cnt <= blk_cnt + 2'd1;
        end
      end

      // Transfer engine
      if (start_ok) begin
        txsr   <= wmem[wrp];
        mosi_r <= wmem[wrp][7];
        hcnt   <= half - 12'd1;
        ecnt   <= 4'd0;
        estate <= E_XFER;
      end else begin
        case (estate)
          E_IDLE: begin
            sck_r <= cpol;
          end
          E_GAP: begin
            sck_r <= cpol;
            if (hcnt != 12'd0) hcnt <= hcnt - 12'd1;
            else estate <= E_IDLE;
          end
          E_XFER: begin
            if (hcnt != 12'd0) begin
              hcnt <= hcnt - 12'd1;
            end else begin
              sck_r <= cpol ^ ~ecnt[0];
              hcnt  <= half - 12'd1;
              ecnt  <= ecnt + 4'd1;
              if (sample_edge) rxsr <= {rxsr[6:0], miso_i};
              if (shift_edge) begin
                mosi_r <= shift_bit;
                txsr   <= txsr << 1;
              end
              if (ecnt == 4'd15) estate <= E_GAP;
            end
          end
          default: estate <= E_IDLE;
        endcase
      end

      // Disabled core: clear everything
      if (!spe) begin
        estate  <= E_IDLE;
        sck_r   <= 1'b0;
        ecnt    <= 4'd0;
        hcnt    <= 12'd0;
        blk_cnt <= 2'd0;
        spif    <= 1'b0;
        wcol    <= 1'b0;
        wwp     <= 2'd0;
        wrp     <= 2'd0;
        wcnt    <= 3'd0;
        rwp     <= 2'd0;
        rrp     <= 2'd0;
        rcnt    <= 3'd0;
      end
    end
  end

  assign dat_o  = dat_r;
  assign ack_o  = ack_r;
  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;

endmodule
