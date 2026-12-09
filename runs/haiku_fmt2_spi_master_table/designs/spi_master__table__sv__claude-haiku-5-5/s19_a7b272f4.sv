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

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_XFER = 2'd1, S_GAP = 2'd2} state_t;

  function automatic logic [11:0] half_of(input logic [3:0] code);
    case (code)
      4'b0000: half_of = 12'd1;
      4'b0001: half_of = 12'd2;
      4'b0010: half_of = 12'd4;
      4'b0011: half_of = 12'd16;
      4'b0100: half_of = 12'd32;
      4'b0101: half_of = 12'd8;
      4'b0110: half_of = 12'd64;
      4'b0111: half_of = 12'd128;
      4'b1000: half_of = 12'd256;
      4'b1001: half_of = 12'd512;
      4'b1010: half_of = 12'd1024;
      4'b1011: half_of = 12'd2048;
      default: half_of = 12'd1;
    endcase
  endfunction

  logic [7:0] spcr_q, sper_q;
  logic       spif_q, wcol_q;
  logic [1:0] blk;

  logic       spe, cpol, cpha, spie;
  logic [1:0] spr, espr, icnt;

  logic [7:0] wmem [0:3];
  logic [1:0] wrp, wrd;
  logic [2:0] wcnt;

  logic [7:0] rmem [0:3];
  logic [1:0] rrp, rrd;
  logic [2:0] rcnt;

  state_t     st;
  logic [3:0] j;
  logic [11:0] cnt;
  logic [7:0] txsh, rxsh;
  logic       sck_q;

  logic [11:0] H;
  logic        acc, wfull, wempty, rfull, rempty;
  logic        wr_push, wr_pop, wcol_set, rd_pop, rd_push, xfer_end;
  logic [7:0]  rbyte_n, spsr_val;

  always_comb begin
    spe   = spcr_q[6];
    cpol  = spcr_q[3];
    cpha  = spcr_q[2];
    spie  = spcr_q[7];
    spr   = spcr_q[1:0];
    espr  = sper_q[1:0];
    icnt  = sper_q[7:6];
    H     = half_of({espr, spr});
    acc   = cyc_i & stb_i & ~ack_o;
    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);
    spsr_val = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
    rbyte_n  = {rxsh[6:0], miso_i};
    wr_push  = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wfull;
    wr_pop   = (st == S_IDLE) & spe & ~wempty;
    rd_pop   = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    xfer_end = spe & (st == S_XFER) & (cnt == 12'd0) & (j == 4'd15);
    rd_push  = xfer_end;
    inta_o   = spif_q & spie;
    mosi_o   = txsh[7];
    sck_o    = sck_q;
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      spif_q <= 1'b0;
      wcol_q <= 1'b0;
      blk    <= 2'd0;
      wrp    <= 2'd0;
      wrd    <= 2'd0;
      wcnt   <= 3'd0;
      rrp    <= 2'd0;
      rrd    <= 2'd0;
      rcnt   <= 3'd0;
      st     <= S_IDLE;
      j      <= 4'd0;
      cnt    <= 12'd0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      sck_q  <= 1'b0;
    end else begin
      ack_o <= 1'b0;

      // Bus access
      if (acc) begin
        ack_o <= 1'b1;
        if (we_i) begin
          case (adr_i)
            2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif_q <= 1'b0;
              if (dat_i[6]) wcol_q <= 1'b0;
            end
            2'd3: sper_q <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_o <= {spcr_q[7:5], 1'b1, spcr_q[3:0]};
            2'd1: dat_o <= spsr_val;
            2'd2: dat_o <= rempty ? 8'h00 : rmem[rrd];
            2'd3: dat_o <= sper_q;
            default: dat_o <= 8'h00;
          endcase
        end
      end

      if (!spe) begin
        // Disabled: clear FIFOs, flags, counters, engine
        wrp    <= 2'd0;
        wrd    <= 2'd0;
        wcnt   <= 3'd0;
        rrp    <= 2'd0;
        rrd    <= 2'd0;
        rcnt   <= 3'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        blk    <= 2'd0;
        st     <= S_IDLE;
        j      <= 4'd0;
        cnt    <= 12'd0;
        sck_q  <= 1'b0;
      end else begin
        // Write FIFO
        if (wr_push) wmem[wrp] <= dat_i;
        wrp  <= wrp + {1'b0, wr_push};
        wrd  <= wrd + {1'b0, wr_pop};
        wcnt <= wcnt + {2'b00, wr_push} - {2'b00, wr_pop};

        // Read FIFO
        if (rd_push) rmem[rrp] <= rbyte_n;
        rrp  <= rrp + {1'b0, rd_push};
        rrd  <= rrd + {1'b0, rd_pop};
        rcnt <= rcnt + {2'b00, rd_push} - {2'b00, rd_pop};

        // Transfer engine
        case (st)
          S_IDLE: begin
            sck_q <= cpol;
            if (!wempty) begin
              st   <= S_XFER;
              txsh <= wmem[wrd];
              j    <= 4'd0;
              cnt  <= H - 12'd1;
            end
          end
          S_XFER: begin
            if (cnt == 12'd0) begin
              sck_q <= ~sck_q;
              cnt   <= H - 12'd1;
              j     <= j + 4'd1;
              if (j[0]) rxsh <= rbyte_n;
              if (cpha == 1'b0 && j[0] && (j != 4'd15))
                txsh <= {txsh[6:0], 1'b0};
              if (cpha == 1'b1 && !j[0] && (j != 4'd0))
                txsh <= {txsh[6:0], 1'b0};
              if (j == 4'd15) st <= S_GAP;
            end else begin
              cnt <= cnt - 12'd1;
            end
          end
          S_GAP: begin
            if (cnt == 12'd0) st <= S_IDLE;
            else              cnt <= cnt - 12'd1;
          end
          default: st <= S_IDLE;
        endcase

        // Flags
        if (acc && we_i && (adr_i == 2'd1)) begin
          if (dat_i[7]) spif_q <= 1'b0;
          if (dat_i[6]) wcol_q <= 1'b0;
        end
        if (wcol_set) wcol_q <= 1'b1;
        if (xfer_end) begin
          if (blk == icnt) begin
            spif_q <= 1'b1;
            blk    <= 2'd0;
          end else begin
            blk <= blk + 2'd1;
          end
        end
      end

      // Register writes that must always take effect
      // (SPCR/SPER handled above in bus access block)
    end
  end

endmodule
