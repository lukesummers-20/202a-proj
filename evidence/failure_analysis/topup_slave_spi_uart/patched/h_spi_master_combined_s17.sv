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

  // ------------------------------------------------------------------
  // Registers and internal state
  // ------------------------------------------------------------------
  logic [7:0]  spcr, sper;
  logic        ack_q;
  logic        spif, wcol;
  logic [1:0]  bc;
  logic        busy;
  logic [3:0]  e;
  logic [10:0] div, hmax;
  logic [7:0]  txs, rxs;

  logic spe, cpol, cpha;
  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];

  logic access;
  assign access = cyc_i & stb_i & ~ack_q;
  assign ack_o  = ack_q;

  // FIFOs
  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wwp, wrp, rwp, rrp;
  logic [2:0] wcnt, rcnt;
  logic [7:0] whead, rhead, rxnext;

  assign whead  = wmem[wrp];
  assign rhead  = rmem[rrp];
  assign rxnext = {rxs[6:0], miso_i};

  logic tick, ld, wpush, rpush, rpop;
  assign tick  = busy & (div == hmax);
  assign ld    = spe & (wcnt != 3'd0) & (~busy | (tick & (e == 4'd15)));
  assign wpush = access & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
  assign rpush = spe & tick & (e == 4'd15);
  assign rpop  = access & ~we_i & (adr_i == 2'd2);

  // ------------------------------------------------------------------
  // Rate code -> half period minus one (in clk cycles)
  // ------------------------------------------------------------------
  always_comb begin
    unique case ({sper[1:0], spcr[1:0]})
      4'b0000: hmax = 11'd0;
      4'b0001: hmax = 11'd1;
      4'b0010: hmax = 11'd3;
      4'b0011: hmax = 11'd15;
      4'b0100: hmax = 11'd31;
      4'b0101: hmax = 11'd7;
      4'b0110: hmax = 11'd63;
      4'b0111: hmax = 11'd127;
      4'b1000: hmax = 11'd255;
      4'b1001: hmax = 11'd511;
      4'b1010: hmax = 11'd1023;
      4'b1011: hmax = 11'd2047;
      default: hmax = 11'd0;
    endcase
  end

  // ------------------------------------------------------------------
  // Bus interface: ack, SPCR/SPER writes, read data
  // ------------------------------------------------------------------
  logic [7:0] rd_val;
  always_comb begin
    unique case (adr_i)
      2'd0: rd_val = spcr;
      2'd1: rd_val = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                      (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2: rd_val = rhead;
      default: rd_val = sper;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr  <= 8'h10;
      sper  <= 8'h00;
      ack_q <= 1'b0;
      dat_o <= 8'h00;
    end else begin
      ack_q <= access;
      if (access) begin
        if (we_i) begin
          unique case (adr_i)
            2'd0: spcr <= dat_i | 8'h10;
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          dat_o <= rd_val;
        end
      end
    end
  end

  // ------------------------------------------------------------------
  // FIFO pointers and counts
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      wwp <= 2'd0; wrp <= 2'd0; wcnt <= 3'd0;
      rwp <= 2'd0; rrp <= 2'd0; rcnt <= 3'd0;
    end else if (!spe) begin
      wwp <= 2'd0; wrp <= 2'd0; wcnt <= 3'd0;
      rwp <= 2'd0; rrp <= 2'd0; rcnt <= 3'd0;
    end else begin
      if (wpush) wwp <= wwp + 2'd1;
      if (ld)    wrp <= wrp + 2'd1;
      wcnt <= wcnt + {2'b00, wpush} - {2'b00, ld};
      if (rpush) rwp <= rwp + 2'd1;
      if (rpop)  rrp <= rrp + 2'd1;
      rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};
    end
  end

  // FIFO storage (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wwp] <= dat_i;
    if (rpush) rmem[rwp] <= rxnext;
  end

  // ------------------------------------------------------------------
  // SPI engine, flags and interrupt
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      busy   <= 1'b0;
      e      <= 4'd0;
      div    <= 11'd0;
      txs    <= 8'd0;
      rxs    <= 8'd0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      bc     <= 2'd0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      inta_o <= 1'b0;
    end else begin
      inta_o <= spif & spcr[7];
      if (!spe) begin
        busy  <= 1'b0;
        sck_o <= 1'b0;
        e     <= 4'd0;
        div   <= 11'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bc    <= 2'd0;
      end else begin
        // bus-side flag clears and collision set
        if (access & we_i & (adr_i == 2'd1)) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (access & we_i & (adr_i == 2'd2) & (wcnt == 3'd4))
          wcol <= 1'b1;

        if (!busy) begin
          sck_o <= cpol;
          if (ld) begin
            busy   <= 1'b1;
            txs    <= whead;
            mosi_o <= whead[7];
            e      <= 4'd0;
            div    <= 11'd0;
          end
        end else if (tick) begin
          div   <= 11'd0;
          sck_o <= ~sck_o;
          e     <= e + 4'd1;
          // receive: sample at trailing edges (odd edge index)
          if (e[0]) rxs <= rxnext;
          // transmit: CPHA=0 update at trailing edges, CPHA=1 at leading edges
          if (cpha ? ~e[0] : e[0]) begin
            txs    <= txs << 1;
            mosi_o <= cpha ? txs[7] : txs[6];
          end
          // byte completion
          if (e == 4'd15) begin
            if (bc == sper[7:6]) begin
              bc   <= 2'd0;
              spif <= 1'b1;
            end else begin
              bc <= bc + 2'd1;
            end
            if (ld) begin
              txs    <= whead;
              if (!cpha) mosi_o <= whead[7];
            end else begin
              busy <= 1'b0;
            end
          end
        end else begin
          div <= div + 11'd1;
        end
      end
    end
  end

endmodule
