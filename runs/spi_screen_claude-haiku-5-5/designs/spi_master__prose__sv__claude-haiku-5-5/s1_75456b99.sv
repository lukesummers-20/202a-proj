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

  state_t      st;
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  txs, rxs;
  logic [11:0] hcnt;
  logic [3:0]  ecnt;
  logic [1:0]  tcnt;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  logic        acc, spe, spe_n, wr_spdr, wfull, wempty, rfull, rempty;
  logic        push_w, start, rd_pop, tog, rx_done, sh_tx, cpol, cpha;
  logic [11:0] hlen;
  logic [7:0]  rx_full, rd_data, spsr;

  always_comb begin
    acc     = cyc_i & stb_i & ~ack_o;
    spe     = spcr[6];
    cpol    = spcr[3];
    cpha    = spcr[2];
    spe_n   = (acc & we_i & (adr_i == 2'd0)) ? dat_i[6] : spcr[6];
    wfull   = (wcnt == 3'd4);
    wempty  = (wcnt == 3'd0);
    rfull   = (rcnt == 3'd4);
    rempty  = (rcnt == 3'd0);
    wr_spdr = acc & we_i & (adr_i == 2'd2) & spe;
    push_w  = wr_spdr & ~wfull;
    start   = (st == S_IDLE) & spe & ~wempty;
    tog     = (st == S_BUSY) & (hcnt == (hlen - 12'd1));
    rx_done = tog & (ecnt == 4'd15);
    rx_full = {rxs[6:0], miso_i};
    rd_pop  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    sh_tx   = tog & (cpha ? (~ecnt[0] & (ecnt != 4'd0)) : ecnt[0]);
    spsr    = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    case ({sper[1:0], spcr[1:0]})
      4'b0000: hlen = 12'd1;
      4'b0001: hlen = 12'd2;
      4'b0010: hlen = 12'd4;
      4'b0011: hlen = 12'd16;
      4'b0100: hlen = 12'd32;
      4'b0101: hlen = 12'd8;
      4'b0110: hlen = 12'd64;
      4'b0111: hlen = 12'd128;
      4'b1000: hlen = 12'd256;
      4'b1001: hlen = 12'd512;
      4'b1010: hlen = 12'd1024;
      4'b1011: hlen = 12'd2048;
      default: hlen = 12'd1;
    endcase

    case (adr_i)
      2'd0:    rd_data = spcr;
      2'd1:    rd_data = spsr;
      2'd2:    rd_data = rmem[rrp];
      default: rd_data = sper;
    endcase

    inta_o = spif & spcr[7];
    mosi_o = txs[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      st     <= S_IDLE;
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_o  <= 1'b0;
      sck_o  <= 1'b0;
      txs    <= 8'h00;
      rxs    <= 8'h00;
      dat_o  <= 8'h00;
      hcnt   <= 12'd0;
      ecnt   <= 4'd0;
      tcnt   <= 2'd0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      wcnt   <= 3'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      rcnt   <= 3'd0;
    end else begin
      ack_o <= acc;
      if (acc) dat_o <= rd_data;
      if (acc & we_i & (adr_i == 2'd0)) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (acc & we_i & (adr_i == 2'd3)) sper <= dat_i;

      if (!spe_n) begin
        st    <= S_IDLE;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        sck_o <= 1'b0;
        wcnt  <= 3'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        rcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        tcnt  <= 2'd0;
      end else begin
        if (acc & we_i & (adr_i == 2'd1)) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wr_spdr & wfull) wcol <= 1'b1;

        if (push_w) wwp <= wwp + 2'd1;
        if (start)  wrp <= wrp + 2'd1;
        wcnt <= wcnt + {2'b0, push_w} - {2'b0, start};

        if (rd_pop)  rrp <= rrp + 2'd1;
        if (rx_done) rwp <= rwp + 2'd1;
        rcnt <= rcnt + {2'b0, rx_done} - {2'b0, rd_pop};

        if (st == S_IDLE) begin
          sck_o <= cpol;
          if (start) begin
            st   <= S_BUSY;
            hcnt <= 12'd0;
            ecnt <= 4'd0;
            txs  <= wmem[wrp];
          end
        end else begin
          if (tog) begin
            hcnt  <= 12'd0;
            sck_o <= ~sck_o;
            ecnt  <= ecnt + 4'd1;
            if (ecnt[0]) rxs <= rx_full;
            if (sh_tx) txs <= {txs[6:0], 1'b0};
            if (rx_done) begin
              st <= S_IDLE;
              if (tcnt == sper[7:6]) begin
                tcnt <= 2'd0;
                spif <= 1'b1;
              end else begin
                tcnt <= tcnt + 2'd1;
              end
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end
      end
    end
  end

  // FIFO storage (no reset required)
  always_ff @(posedge clk_i) begin
    if (push_w)  wmem[wwp] <= dat_i;
    if (rx_done) rmem[rwp] <= rx_full;
  end

endmodule
