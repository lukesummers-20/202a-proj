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
  state_t st;

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [1:0]  bc;
  logic [7:0]  wf [0:3];
  logic [7:0]  rf [0:3];
  logic [2:0]  wcnt, rcnt;
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [7:0]  txsh, rxsh;
  logic [3:0]  ek;
  logic [11:0] hc;
  logic [11:0] hm1;
  logic [3:0]  rate;

  logic acc, spe, cpol, cpha;
  logic wr_spdr, rd_spdr, start, wpush, wpop, rpush, rpop, tick;
  logic sample_now, shift_now;
  logic [7:0] rx_full, rxnext;

  assign rate      = {sper[1:0], spcr[1:0]};
  assign spe       = spcr[6];
  assign cpol      = spcr[3];
  assign cpha      = spcr[2];
  assign acc       = cyc_i & stb_i & ~ack_o;
  assign wr_spdr   = acc & we_i & (adr_i == 2'd2) & spe;
  assign rd_spdr   = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
  assign wpush     = wr_spdr & (wcnt != 3'd4);
  assign start     = (st == S_IDLE) & spe & (wcnt != 3'd0);
  assign wpop      = start;
  assign rpop      = rd_spdr;
  assign tick      = (hc == hm1);
  assign rpush     = (st == S_BUSY) & tick & (ek == 4'd15);
  assign sample_now = cpha ? ek[0] : ~ek[0];
  assign shift_now  = cpha ? (~ek[0] & (ek != 4'd0)) : ek[0];
  assign rx_full   = {rxsh[6:0], miso_i};
  assign rxnext    = sample_now ? rx_full : rxsh;

  // half period minus one, in clk_i cycles, from rate code {ESPR,SPR}
  always_comb begin
    case (rate)
      4'b0000: hm1 = 12'd0;
      4'b0001: hm1 = 12'd1;
      4'b0010: hm1 = 12'd3;
      4'b0011: hm1 = 12'd15;
      4'b0100: hm1 = 12'd31;
      4'b0101: hm1 = 12'd7;
      4'b0110: hm1 = 12'd63;
      4'b0111: hm1 = 12'd127;
      4'b1000: hm1 = 12'd255;
      4'b1001: hm1 = 12'd511;
      4'b1010: hm1 = 12'd1023;
      4'b1011: hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      st     <= S_IDLE;
      bc     <= 2'd0;
      ek     <= 4'd0;
      hc     <= 12'd0;
      txsh   <= 8'd0;
      rxsh   <= 8'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      // ---------------- bus register access ----------------
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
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
            2'd1: dat_o <= {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                            (rcnt == 3'd4), (rcnt == 3'd0)};
            2'd2: dat_o <= rf[rrp];
            2'd3: dat_o <= sper;
          endcase
        end
      end

      // ---------------- write FIFO ----------------
      if (wr_spdr && (wcnt == 3'd4)) wcol <= 1'b1;
      if (wpush) begin
        wf[wwp] <= dat_i;
        wwp     <= wwp + 2'd1;
      end
      if (wpop) wrp <= wrp + 2'd1;
      if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
      else if (wpop && !wpush) wcnt <= wcnt - 3'd1;

      // ---------------- read FIFO ----------------
      if (rpush) begin
        rf[rwp] <= rxnext;
        rwp     <= rwp + 2'd1;
      end
      if (rpop) rrp <= rrp + 2'd1;
      if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
      else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

      // ---------------- SPI core ----------------
      if (!spe) begin
        st   <= S_IDLE;
        sck_o <= 1'b0;
        spif <= 1'b0;
        wcol <= 1'b0;
        bc   <= 2'd0;
        ek   <= 4'd0;
        hc   <= 12'd0;
        wcnt <= 3'd0;
        rcnt <= 3'd0;
        wwp  <= 2'd0;
        wrp  <= 2'd0;
        rwp  <= 2'd0;
        rrp  <= 2'd0;
      end else begin
        case (st)
          S_IDLE: begin
            sck_o <= cpol;
            if (start) begin
              st     <= S_BUSY;
              mosi_o <= wf[wrp][7];
              txsh   <= {wf[wrp][6:0], 1'b0};
              ek     <= 4'd0;
              hc     <= 12'd0;
            end
          end

          S_BUSY: begin
            if (tick) begin
              hc    <= 12'd0;
              ek    <= ek + 4'd1;
              sck_o <= ~sck_o;
              if (sample_now) rxsh <= rx_full;
              if (shift_now) begin
                mosi_o <= txsh[7];
                txsh   <= {txsh[6:0], 1'b0};
              end
              if (ek == 4'd15) begin
                st <= S_IDLE;
                if (bc == sper[7:6]) begin
                  spif <= 1'b1;
                  bc   <= 2'd0;
                end else begin
                  bc <= bc + 2'd1;
                end
              end
            end else begin
              hc <= hc + 12'd1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
