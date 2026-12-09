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

  // half-period terminal count (half period - 1) for a rate code {ESPR, SPR}
  function automatic logic [11:0] hmax_of(input logic [3:0] code);
    case (code)
      4'b0000: hmax_of = 12'd0;     // period 2
      4'b0001: hmax_of = 12'd1;     // period 4
      4'b0010: hmax_of = 12'd3;     // period 8
      4'b0011: hmax_of = 12'd15;    // period 32
      4'b0100: hmax_of = 12'd31;    // period 64
      4'b0101: hmax_of = 12'd7;     // period 16
      4'b0110: hmax_of = 12'd63;    // period 128
      4'b0111: hmax_of = 12'd127;   // period 256
      4'b1000: hmax_of = 12'd255;   // period 512
      4'b1001: hmax_of = 12'd511;   // period 1024
      4'b1010: hmax_of = 12'd1023;  // period 2048
      4'b1011: hmax_of = 12'd2047;  // period 4096
      default: hmax_of = 12'd0;
    endcase
  endfunction

  typedef enum logic [1:0] {S_IDLE, S_BUSY, S_GAP} state_t;
  state_t state;

  logic [7:0]  spcr;
  logic [7:0]  sper;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wrp, wwp, rrp, rwp;
  logic [2:0]  wcnt, rcnt;
  logic        txpend;
  logic [7:0]  txb, txs, rxs;
  logic [11:0] hcnt;
  logic [3:0]  ecnt;
  logic [1:0]  bcnt;
  logic        spif, wcol;

  logic        spe, cpol, cpha;
  logic [11:0] hmax;
  logic        acc, wr_spdr, rd_spdr, wpush, wpop, rpush, rpop, tick;
  logic        wempty, wfull, rempty, rfull;
  logic [7:0]  rx_byte;

  assign spe    = spcr[6];
  assign cpol   = spcr[3];
  assign cpha   = spcr[2];
  assign hmax   = hmax_of({sper[1:0], spcr[1:0]});

  assign acc     = cyc_i & stb_i & ~ack_o;
  assign wr_spdr = acc & we_i  & (adr_i == 2'd2);
  assign rd_spdr = acc & ~we_i & (adr_i == 2'd2);

  assign wpush = wr_spdr & spe & (wcnt != 3'd4);
  assign wpop  = ~txpend & spe & (wcnt != 3'd0) & (state == S_IDLE);
  assign tick  = (state == S_BUSY) & (hcnt == hmax);
  assign rpush = tick & (ecnt == 4'd15);
  assign rpop  = rd_spdr & (rcnt != 3'd0);
  assign rx_byte = {rxs[6:0], miso_i};

  assign wempty = (wcnt == 3'd0);
  assign wfull  = (wcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);

  assign inta_o = spif & spcr[7];

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      state   <= S_IDLE;
      txpend  <= 1'b0;
      txb     <= 8'h00;
      txs     <= 8'h00;
      rxs     <= 8'h00;
      hcnt    <= 12'd0;
      ecnt    <= 4'd0;
      bcnt    <= 2'd0;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wrp     <= 2'd0;
      wwp     <= 2'd0;
      rrp     <= 2'd0;
      rwp     <= 2'd0;
      wcnt    <= 3'd0;
      rcnt    <= 3'd0;
    end else begin
      ack_o <= acc;

      // ---------- bus reads ----------
      if (acc && !we_i) begin
        case (adr_i)
          2'd0: dat_o <= spcr;
          2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o <= rmem[rrp];
          2'd3: dat_o <= sper;
          default: dat_o <= 8'h00;
        endcase
      end

      // ---------- bus writes ----------
      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      if (wr_spdr && spe && wfull) wcol <= 1'b1;

      // ---------- disabled / enabled core ----------
      if (!spe) begin
        state  <= S_IDLE;
        txpend <= 1'b0;
        hcnt   <= 12'd0;
        ecnt   <= 4'd0;
        sck_o  <= 1'b0;
        mosi_o <= 1'b0;
        bcnt   <= 2'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wrp    <= 2'd0;
        wwp    <= 2'd0;
        rrp    <= 2'd0;
        rwp    <= 2'd0;
        wcnt   <= 3'd0;
        rcnt   <= 3'd0;
      end else begin
        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) begin
          txb <= wmem[wrp];
          wrp <= wrp + 2'd1;
          txpend <= 1'b1;
        end
        wcnt <= wcnt + {2'b0, wpush} - {2'b0, wpop};

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_byte;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        rcnt <= rcnt + {2'b0, rpush} - {2'b0, rpop};

        // SPI engine
        case (state)
          S_IDLE: begin
            sck_o <= cpol;
            if (txpend) begin
              state  <= S_BUSY;
              hcnt   <= 12'd0;
              ecnt   <= 4'd0;
              txpend <= 1'b0;
              if (cpha) begin
                txs <= txb;
              end else begin
                mosi_o <= txb[7];
                txs    <= {txb[6:0], 1'b0};
              end
            end
          end

          S_BUSY: begin
            if (hcnt == hmax) begin
              hcnt <= 12'd0;
              ecnt <= ecnt + 4'd1;
              sck_o <= ~sck_o;
              if (!ecnt[0]) begin
                // leading edge
                if (cpha) begin
                  mosi_o <= txs[7];
                  txs    <= {txs[6:0], 1'b0};
                end
              end else begin
                // trailing edge: sample miso
                rxs <= rx_byte;
                if (ecnt == 4'd15) begin
                  state <= S_GAP;
                  if (bcnt == sper[7:6]) begin
                    bcnt <= 2'd0;
                    spif <= 1'b1;
                  end else begin
                    bcnt <= bcnt + 2'd1;
                  end
                end else if (!cpha) begin
                  mosi_o <= txs[7];
                  txs    <= {txs[6:0], 1'b0};
                end
              end
            end else begin
              hcnt <= hcnt + 12'd1;
            end
          end

          S_GAP: begin
            if (hcnt == hmax) begin
              state <= S_IDLE;
              hcnt  <= 12'd0;
            end else begin
              hcnt <= hcnt + 12'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
