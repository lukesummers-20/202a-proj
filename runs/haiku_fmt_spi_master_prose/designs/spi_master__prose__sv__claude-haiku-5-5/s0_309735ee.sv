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

  typedef enum logic [0:0] {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;
  state_t state;

  logic [7:0] spcr;
  logic [7:0] sper;
  logic       spif;
  logic       wcol;

  logic [7:0] wmem [0:3];
  logic [1:0] wwp;
  logic [1:0] wrp;
  logic [2:0] wcnt;

  logic [7:0] rmem [0:3];
  logic [1:0] rwp;
  logic [1:0] rrp;
  logic [2:0] rcnt;

  logic [7:0] txs;
  logic [7:0] rxs;
  logic       txv;
  logic [3:0] ecnt;
  logic [11:0] hcnt;
  logic [1:0] bcnt;

  logic       spe;
  logic       cpol;
  logic       cpha;
  logic [11:0] hrl;

  logic       acc;
  logic [7:0] rdata;
  logic       wpush;
  logic       wcolset;
  logic       wpop;
  logic       rpush;
  logic       rpop;
  logic [7:0] rdone;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];

  always_comb begin
    acc = cyc_i & stb_i & ~ack_o;
  end

  // Half period minus one, in clk cycles, from rate code {ESPR, SPR}
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'b0000: hrl = 12'd0;     // period 2
      4'b0001: hrl = 12'd1;     // period 4
      4'b0010: hrl = 12'd3;     // period 8
      4'b0011: hrl = 12'd15;    // period 32
      4'b0100: hrl = 12'd31;    // period 64
      4'b0101: hrl = 12'd7;     // period 16
      4'b0110: hrl = 12'd63;    // period 128
      4'b0111: hrl = 12'd127;   // period 256
      4'b1000: hrl = 12'd255;   // period 512
      4'b1001: hrl = 12'd511;   // period 1024
      4'b1010: hrl = 12'd1023;  // period 2048
      4'b1011: hrl = 12'd2047;  // period 4096
      default: hrl = 12'd0;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0: rdata = spcr;
      2'd1: rdata = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                     (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2: rdata = (rcnt != 3'd0) ? rmem[rrp] : 8'h00;
      default: rdata = sper;
    endcase
  end

  always_comb begin
    wpush   = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
    wcolset = acc & we_i & (adr_i == 2'd2) & spe & (wcnt == 3'd4);
    wpop    = (state == S_IDLE) & ~txv & spe & (wcnt != 3'd0);
    rpush   = (state == S_RUN) & (hcnt == 12'd0) & (ecnt == 4'd15);
    rpop    = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
    rdone   = cpha ? {rxs[6:0], miso_i} : rxs;
  end

  always_comb begin
    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      wcnt    <= 3'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      rcnt    <= 3'd0;
      txs     <= 8'h00;
      rxs     <= 8'h00;
      txv     <= 1'b0;
      ecnt    <= 4'd0;
      hcnt    <= 12'd0;
      bcnt    <= 2'd0;
      state   <= S_IDLE;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      ack_o <= acc;
      if (acc && !we_i) dat_o <= rdata;

      // SPCR and SPER are writable at all times
      if (acc && we_i && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (acc && we_i && adr_i == 2'd3) sper <= dat_i;

      if (!spe) begin
        // Disabled: reset core state
        sck_o  <= 1'b0;
        state  <= S_IDLE;
        txv    <= 1'b0;
        hcnt   <= 12'd0;
        ecnt   <= 4'd0;
        bcnt   <= 2'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        wcnt   <= 3'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        rcnt   <= 3'd0;
      end else begin
        // SPSR write clears flags
        if (acc && we_i && adr_i == 2'd1) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcolset) wcol <= 1'b1;

        // Write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        if (wpush && !wpop) wcnt <= wcnt + 3'd1;
        else if (wpop && !wpush) wcnt <= wcnt - 3'd1;

        // Read FIFO
        if (rpush) begin
          rmem[rwp] <= rdone;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush && !rpop) rcnt <= rcnt + 3'd1;
        else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

        // Block counter / SPIF
        if (rpush) begin
          if (bcnt == sper[7:6]) begin
            spif <= 1'b1;
            bcnt <= 2'd0;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end

        // Transfer engine
        case (state)
          S_IDLE: begin
            sck_o <= cpol;
            if (wpop) begin
              txs    <= wmem[wrp];
              mosi_o <= wmem[wrp][7];
              txv    <= 1'b1;
            end
            if (hcnt != 12'd0) begin
              hcnt <= hcnt - 12'd1;
            end else if (txv) begin
              // Edge 0 (leading edge) of a new byte
              state <= S_RUN;
              txv   <= 1'b0;
              sck_o <= ~cpol;
              ecnt  <= 4'd1;
              hcnt  <= hrl;
              if (!cpha) rxs <= {rxs[6:0], miso_i};
            end
          end

          S_RUN: begin
            if (hcnt == 12'd0) begin
              hcnt  <= hrl;
              sck_o <= ~sck_o;
              ecnt  <= ecnt + 4'd1;
              if (cpha ? ecnt[0] : !ecnt[0])
                rxs <= {rxs[6:0], miso_i};
              if (cpha ? (!ecnt[0] && ecnt != 4'd0) : (ecnt[0] && ecnt != 4'd15)) begin
                txs    <= {txs[6:0], 1'b0};
                mosi_o <= txs[6];
              end
              if (ecnt == 4'd15) state <= S_IDLE;
            end else begin
              hcnt <= hcnt - 12'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
