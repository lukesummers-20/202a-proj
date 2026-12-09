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

  typedef enum logic [1:0] {S_IDLE, S_RUN, S_GAP} state_t;
  state_t state;

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wrp, wwp, rrp, rwp;
  logic [2:0]  wcnt, rcnt;
  logic [10:0] hc;
  logic [3:0]  ecnt;
  logic [7:0]  tx_sh, rx_sh;
  logic        mosi_q, sck_q;
  logic [1:0]  blk;

  logic [10:0] hlim;
  logic        spe, cpol, cpha;
  logic        acc, wr_push, wr_pop, rd_push, rd_pop, wcol_set, tick;
  logic [7:0]  rx_final;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];

  // half-period minus one, in clk_i cycles, from rate code {ESPR, SPR}
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'b0000: hlim = 11'd0;
      4'b0001: hlim = 11'd1;
      4'b0010: hlim = 11'd3;
      4'b0011: hlim = 11'd15;
      4'b0100: hlim = 11'd31;
      4'b0101: hlim = 11'd7;
      4'b0110: hlim = 11'd63;
      4'b0111: hlim = 11'd127;
      4'b1000: hlim = 11'd255;
      4'b1001: hlim = 11'd511;
      4'b1010: hlim = 11'd1023;
      4'b1011: hlim = 11'd2047;
      default: hlim = 11'd0;
    endcase
  end

  always_comb begin
    acc      = cyc_i && stb_i && !ack_o;
    wr_push  = acc && we_i && (adr_i == 2'd2) && spe && (wcnt != 3'd4);
    wcol_set = acc && we_i && (adr_i == 2'd2) && spe && (wcnt == 3'd4);
    wr_pop   = spe && (state == S_IDLE) && (wcnt != 3'd0);
    rd_pop   = acc && !we_i && (adr_i == 2'd2);
    tick     = (state == S_RUN) && (hc == hlim);
    rd_push  = spe && tick && (ecnt == 4'd15);
    rx_final = {rx_sh[6:0], miso_i};
  end

  always_comb begin
    sck_o  = spe & sck_q;
    mosi_o = mosi_q;
    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      state  <= S_IDLE;
      hc     <= 11'd0;
      ecnt   <= 4'd0;
      tx_sh  <= 8'h00;
      rx_sh  <= 8'h00;
      mosi_q <= 1'b0;
      sck_q  <= 1'b0;
      blk    <= 2'd0;
      wrp    <= 2'd0;
      wwp    <= 2'd0;
      rrp    <= 2'd0;
      rwp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
    end else begin
      ack_o <= 1'b0;

      // ---------------- bus interface ----------------
      if (acc) begin
        ack_o <= 1'b1;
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
            2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1: dat_o <= {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                            (rcnt == 3'd4), (rcnt == 3'd0)};
            2'd2: dat_o <= rmem[rrp];
            2'd3: dat_o <= sper;
            default: dat_o <= 8'h00;
          endcase
        end
      end
      if (wcol_set) wcol <= 1'b1;

      // ---------------- write FIFO ----------------
      if (wr_push) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (wr_pop) wrp <= wrp + 2'd1;
      if (wr_push && !wr_pop)      wcnt <= wcnt + 3'd1;
      else if (wr_pop && !wr_push) wcnt <= wcnt - 3'd1;

      // ---------------- read FIFO ----------------
      if (rd_push) begin
        rmem[rwp] <= rx_final;
        rwp <= rwp + 2'd1;
      end
      if (rd_pop) rrp <= rrp + 2'd1;
      if (rd_push && !rd_pop)      rcnt <= rcnt + 3'd1;
      else if (rd_pop && !rd_push) rcnt <= rcnt - 3'd1;

      // ---------------- SPI core ----------------
      if (!spe) begin
        state  <= S_IDLE;
        sck_q  <= 1'b0;
        hc     <= 11'd0;
        ecnt   <= 4'd0;
        blk    <= 2'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        mosi_q <= 1'b0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        wcnt   <= 3'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        rcnt   <= 3'd0;
      end else begin
        case (state)
          S_IDLE: begin
            sck_q <= cpol;
            hc    <= 11'd0;
            ecnt  <= 4'd0;
            if (wr_pop) begin
              tx_sh  <= wmem[wrp];
              mosi_q <= cpha ? 1'b0 : wmem[wrp][7];
              state  <= S_RUN;
            end
          end

          S_RUN: begin
            if (hc == hlim) begin
              hc    <= 11'd0;
              sck_q <= ~sck_q;
              ecnt  <= ecnt + 4'd1;
              if (ecnt[0]) begin
                // trailing edge: sample miso, prepare next bit for CPHA=0
                rx_sh <= {rx_sh[6:0], miso_i};
                if (!cpha) begin
                  tx_sh  <= {tx_sh[6:0], 1'b0};
                  mosi_q <= tx_sh[6];
                end
                if (ecnt == 4'd15) begin
                  state <= S_GAP;
                  if (blk == sper[7:6]) begin
                    spif <= 1'b1;
                    blk  <= 2'd0;
                  end else begin
                    blk <= blk + 2'd1;
                  end
                end
              end else begin
                // leading edge: output next bit for CPHA=1
                if (cpha) begin
                  mosi_q <= tx_sh[7];
                  tx_sh  <= {tx_sh[6:0], 1'b0};
                end
              end
            end else begin
              hc <= hc + 11'd1;
            end
          end

          S_GAP: begin
            sck_q <= cpol;
            if (hc == hlim) begin
              hc    <= 11'd0;
              state <= S_IDLE;
            end else begin
              hc <= hc + 11'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
