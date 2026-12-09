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

  // Registers
  logic [7:0]  spcr, sper;
  logic        spif, wcol, ack_q;
  logic [7:0]  dat_q;

  // FIFOs
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wrp, wwp, rrp, rwp;
  logic [2:0]  wcnt, rcnt;

  // Transfer engine
  logic        busy;
  logic [3:0]  k;
  logic [11:0] cnt;
  logic        sck_q;
  logic [7:0]  tx_sh, rx_sh;
  logic [1:0]  bcnt;

  // Combinational helpers
  logic        spe, cpol, cpha;
  logic [1:0]  icnt;
  logic [3:0]  code;
  logic [11:0] half, hm1;
  logic        accept, wpush, wcol_set, wstart, rpush, rpop, complete;
  logic [7:0]  rbyte, rdmux;
  logic        wfull, wempty, rfull, rempty;

  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    icnt = sper[7:6];
    code = {sper[1:0], spcr[1:0]};

    case (code)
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
    hm1 = half - 12'd1;

    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    accept   = cyc_i & stb_i & ~ack_q;
    wpush    = accept & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wcol_set = accept & we_i & (adr_i == 2'd2) & spe & wfull;
    wstart   = ~busy & spe & ~wempty;
    complete = busy & (cnt == hm1) & (cpha ? (k == 4'd15) : (k == 4'd14));
    rpush    = complete;
    rpop     = accept & ~we_i & (adr_i == 2'd2) & ~rempty;
    rbyte    = {rx_sh[6:0], miso_i};

    case (adr_i)
      2'd0:    rdmux = spcr;
      2'd1:    rdmux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rdmux = rempty ? 8'h00 : rmem[rrp];
      default: rdmux = sper;
    endcase

    sck_o  = sck_q & spe;
    mosi_o = tx_sh[7];
    inta_o = spif & spcr[7];
  end

  assign ack_o = ack_q;
  assign dat_o = dat_q;

  // Control and engine registers
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr  <= 8'h10;
      sper  <= 8'h00;
      spif  <= 1'b0;
      wcol  <= 1'b0;
      ack_q <= 1'b0;
      dat_q <= 8'h00;
      wrp   <= 2'd0;
      wwp   <= 2'd0;
      rrp   <= 2'd0;
      rwp   <= 2'd0;
      wcnt  <= 3'd0;
      rcnt  <= 3'd0;
      busy  <= 1'b0;
      k     <= 4'd0;
      cnt   <= 12'd0;
      sck_q <= 1'b0;
      tx_sh <= 8'h00;
      rx_sh <= 8'h00;
      bcnt  <= 2'd0;
    end else begin
      ack_q <= accept;

      // Bus register access
      if (accept) begin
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
          dat_q <= rdmux;
        end
      end

      if (!spe) begin
        // Core disabled: reset all core state
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        busy  <= 1'b0;
        k     <= 4'd0;
        cnt   <= 12'd0;
        bcnt  <= 2'd0;
        sck_q <= 1'b0;
      end else begin
        // Write FIFO bookkeeping
        if (wpush) wwp <= wwp + 2'd1;
        if (wstart) begin
          wrp   <= wrp + 2'd1;
          tx_sh <= wmem[wrp];
        end
        if (wpush && !wstart)      wcnt <= wcnt + 3'd1;
        else if (wstart && !wpush) wcnt <= wcnt - 3'd1;

        if (wcol_set) wcol <= 1'b1;

        // Read FIFO bookkeeping
        if (rpush) rwp <= rwp + 2'd1;
        if (rpop)  rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

        // Transfer engine
        if (!busy) begin
          sck_q <= cpol;
          if (wstart) begin
            busy <= 1'b1;
            cnt  <= 12'd0;
            k    <= 4'd0;
          end
        end else if (cnt == hm1) begin
          cnt   <= 12'd0;
          k     <= k + 4'd1;
          sck_q <= k[0] ? cpol : ~cpol;
          if (k == 4'd15) busy <= 1'b0;

          // MOSI shift: CPHA=0 on trailing edges, CPHA=1 on leading edges (after first)
          if (cpha ? (!k[0] && (k != 4'd0)) : k[0])
            tx_sh <= {tx_sh[6:0], 1'b0};

          // MISO sample: CPHA=0 on leading edges, CPHA=1 on trailing edges
          if (cpha ? k[0] : !k[0])
            rx_sh <= rbyte;

          if (complete) begin
            if (bcnt == icnt) begin
              bcnt <= 2'd0;
              spif <= 1'b1;
            end else begin
              bcnt <= bcnt + 2'd1;
            end
          end
        end else begin
          cnt <= cnt + 12'd1;
        end
      end
    end
  end

  // FIFO storage (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wwp] <= dat_i;
    if (rpush) rmem[rwp] <= rbyte;
  end

endmodule
