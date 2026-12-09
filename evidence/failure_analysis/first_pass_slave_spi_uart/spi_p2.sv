module spi_master_inner (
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

  logic [7:0] spcr, sper;
  logic       spif, wcol;
  logic [1:0] bcnt;
  logic       ack;

  logic [7:0] wmem [0:3];
  logic [1:0] wwp, wrp;
  logic [2:0] wcnt;
  logic [7:0] rmem [0:3];
  logic [1:0] rwp, rrp;
  logic [2:0] rcnt;

  state_t      state;
  logic [3:0]  k;
  logic [11:0] c;
  logic [7:0]  txs, rxs;

  // combinational helpers
  logic        accept, enabled, cpol, cpha;
  logic [11:0] half;
  logic [7:0]  rd_val;
  logic        spdr_wr, spdr_rd, wpush, eng_pop, rpush;
  logic [7:0]  rx_byte;

  always_comb begin
    accept  = cyc_i & stb_i & ~ack;
    enabled = spcr[6];
    cpol    = spcr[3];
    cpha    = spcr[2];

    case ({sper[1:0], spcr[1:0]})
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

    case (adr_i)
      2'd0:    rd_val = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1:    rd_val = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                         (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2:    rd_val = (rcnt != 3'd0) ? rmem[rrp] : 8'h00;
      default: rd_val = sper;
    endcase

    spdr_wr = accept & we_i & (adr_i == 2'd2) & enabled;
    spdr_rd = accept & ~we_i & (adr_i == 2'd2);
    wpush   = spdr_wr & (wcnt != 3'd4);
    eng_pop = enabled & (wcnt != 3'd0) &
              ((state == S_IDLE) | ((c == 12'd0) & (k == 4'd15)));
    rpush   = enabled & (state == S_BUSY) & (c == 12'd0) & (k == 4'd15);
    rx_byte = {rxs[6:0], miso_i};
  end

  always_comb begin
    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      bcnt   <= 2'd0;
      ack    <= 1'b0;
      dat_o  <= 8'h00;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      wcnt   <= 3'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      rcnt   <= 3'd0;
      state  <= S_IDLE;
      k      <= 4'd0;
      c      <= 12'd0;
      txs    <= 8'd0;
      rxs    <= 8'd0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      ack_o  <= 1'b0;
    end else begin
      ack   <= accept;
      ack_o <= accept;

      if (accept && !we_i) dat_o <= rd_val;

      if (accept && we_i) begin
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

      if (spdr_wr && (wcnt == 3'd4)) wcol <= 1'b1;

      if (!enabled) begin
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bcnt  <= 2'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        wcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        rcnt  <= 3'd0;
        state <= S_IDLE;
        k     <= 4'd0;
        c     <= 12'd0;
        sck_o <= 1'b0;
      end else begin
        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (eng_pop) wrp <= wrp + 2'd1;
        if (wpush && !eng_pop)      wcnt <= wcnt + 3'd1;
        else if (!wpush && eng_pop) wcnt <= wcnt - 3'd1;

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_byte;
          rwp <= rwp + 2'd1;
        end
        if (spdr_rd) rrp <= rrp + 2'd1;
        if (rpush && !spdr_rd)      rcnt <= rcnt + 3'd1;
        else if (!rpush && spdr_rd) rcnt <= rcnt - 3'd1;

        // transfer engine
        case (state)
          S_IDLE: begin
            sck_o <= cpol;
            if (eng_pop) begin
              txs    <= {wmem[wrp][6:0], 1'b0};
              mosi_o <= wmem[wrp][7];
              k      <= 4'd0;
              c      <= half - 12'd1;
              state  <= S_BUSY;
            end
          end

          S_BUSY: begin
            if (c == 12'd0) begin
              // edge k: even = leading (away from CPOL), odd = trailing (back)
              sck_o <= k[0] ? cpol : ~cpol;
              if (k[0]) rxs <= {rxs[6:0], miso_i};

              if (cpha == 1'b0) begin
                if (k[0] && (k != 4'd15)) begin
                  mosi_o <= txs[7];
                  txs    <= {txs[6:0], 1'b0};
                end
              end else begin
                if (!k[0] && (k != 4'd0)) begin
                  mosi_o <= txs[7];
                  txs    <= {txs[6:0], 1'b0};
                end
              end

              if (k == 4'd15) begin
                if (bcnt == sper[7:6]) begin
                  spif <= 1'b1;
                  bcnt <= 2'd0;
                end else begin
                  bcnt <= bcnt + 2'd1;
                end
                if (wcnt != 3'd0) begin
                  txs    <= {wmem[wrp][6:0], 1'b0};
                  mosi_o <= wmem[wrp][7];
                  k      <= 4'd0;
                  c      <= half - 12'd1;
                end else begin
                  state <= S_IDLE;
                end
              end else begin
                k <= k + 4'd1;
                c <= half - 12'd1;
              end
            end else begin
              c <= c - 12'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule

module spi_master (input logic clk_i, input logic rst_i, input logic cyc_i, input logic stb_i, input logic [1:0] adr_i,
 input logic we_i, input logic [7:0] dat_i, output logic [7:0] dat_o, output logic ack_o, output logic inta_o,
 output logic sck_o, output logic mosi_o, input logic miso_i);
 logic mosi_int; logic sck_d, mosi_d, hold_r, held_r;
 spi_master_inner u(.clk_i,.rst_i,.cyc_i,.stb_i,.adr_i,.we_i,.dat_i,.dat_o,.ack_o,.inta_o,.sck_o,.mosi_o(mosi_int),.miso_i);
 wire cpha = u.spcr[2]; wire cpol = u.spcr[3];
 wire trailing_now = (sck_o==cpol) && (sck_d!=cpol);
 wire held = trailing_now ? mosi_d : held_r;
 assign mosi_o = (cpha && (trailing_now || (hold_r && sck_o==cpol))) ? held : mosi_int;
 always_ff @(posedge clk_i or negedge rst_i) if (!rst_i) begin sck_d<=0; mosi_d<=0; hold_r<=0; held_r<=0; end else begin
   sck_d<=sck_o; mosi_d<=mosi_o; held_r<=held;
   if (sck_o!=cpol) hold_r<=0; else if (trailing_now) hold_r<=1; end
endmodule
