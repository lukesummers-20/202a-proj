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

  // ---------------- state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic        busy;
  logic [3:0]  k;
  logic [11:0] cnt;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  tcnt;

  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wwr, wrd, rwr, rrd;
  logic [2:0]  wcnt, rcnt;

  // ---------------- combinational ----------------
  logic        spe, cpol, cpha;
  logic [1:0]  icnt;
  logic [3:0]  rate;
  logic [11:0] half;
  logic        tick, start, done, acc;
  logic        wfull, wempty, rfull, rempty;
  logic        wpush, rpush, rpop;
  logic [7:0]  rxnext;
  logic [7:0]  rdmux;

  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    icnt = sper[7:6];
    rate = {sper[1:0], spcr[1:0]};

    case (rate)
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
      default: half = 12'd2048;
    endcase

    tick   = (cnt == (half - 12'd1));
    acc    = cyc_i & stb_i & ~ack_o;

    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    start  = ~busy & spe & ~wempty;
    done   = busy & spe & tick & (k == 4'd15);

    wpush  = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    rpush  = done & ~rfull;
    rpop   = acc & ~we_i & (adr_i == 2'd2) & ~rempty;

    rxnext = {rxsh[6:0], miso_i};

    case (adr_i)
      2'd0: rdmux = spcr;
      2'd1: rdmux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2: rdmux = (rempty) ? 8'h00 : rmem[rrd];
      2'd3: rdmux = sper;
      default: rdmux = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = spif & spcr[7];
  end

  // ---------------- bus interface ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      ack_o <= 1'b0;
      dat_o <= 8'h00;
    end else begin
      ack_o <= acc;
      if (acc & ~we_i) dat_o <= rdmux;
    end
  end

  // ---------------- control registers ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr <= 8'h10;
      sper <= 8'h00;
    end else if (acc & we_i) begin
      if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (adr_i == 2'd3) sper <= dat_i;
    end
  end

  // ---------------- flags ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spif <= 1'b0;
      wcol <= 1'b0;
    end else if (!spe) begin
      spif <= 1'b0;
      wcol <= 1'b0;
    end else begin
      if (acc & we_i & (adr_i == 2'd1)) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (acc & we_i & (adr_i == 2'd2) & wfull) wcol <= 1'b1;
      if (done && (tcnt == icnt)) spif <= 1'b1;
    end
  end

  // ---------------- write FIFO ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      wwr  <= 2'd0;
      wrd  <= 2'd0;
      wcnt <= 3'd0;
    end else if (!spe) begin
      wwr  <= 2'd0;
      wrd  <= 2'd0;
      wcnt <= 3'd0;
    end else begin
      if (wpush) wwr <= wwr + 2'd1;
      if (start) wrd <= wrd + 2'd1;
      if (wpush & ~start)      wcnt <= wcnt + 3'd1;
      else if (start & ~wpush) wcnt <= wcnt - 3'd1;
    end
  end

  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wwr] <= dat_i;
  end

  // ---------------- read FIFO ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      rwr  <= 2'd0;
      rrd  <= 2'd0;
      rcnt <= 3'd0;
    end else if (!spe) begin
      rwr  <= 2'd0;
      rrd  <= 2'd0;
      rcnt <= 3'd0;
    end else begin
      if (rpush) rwr <= rwr + 2'd1;
      if (rpop)  rrd <= rrd + 2'd1;
      if (rpush & ~rpop)      rcnt <= rcnt + 3'd1;
      else if (rpop & ~rpush) rcnt <= rcnt - 3'd1;
    end
  end

  always_ff @(posedge clk_i) begin
    if (rpush) rmem[rwr] <= rxnext;
  end

  // ---------------- transfer engine ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      busy <= 1'b0;
      k    <= 4'd0;
      cnt  <= 12'd0;
      txsh <= 8'h00;
      rxsh <= 8'h00;
      mosi_o <= 1'b0;
      sck_o  <= 1'b0;
      tcnt   <= 2'd0;
    end else if (!spe) begin
      busy  <= 1'b0;
      k     <= 4'd0;
      cnt   <= 12'd0;
      sck_o <= 1'b0;
      tcnt  <= 2'd0;
    end else if (busy) begin
      if (tick) begin
        cnt   <= 12'd0;
        k     <= k + 4'd1;
        sck_o <= ~sck_o;
        if (done) begin
          busy <= 1'b0;
          tcnt <= (tcnt == icnt) ? 2'd0 : (tcnt + 2'd1);
        end
        if (!cpha) begin
          if (k[0]) begin
            txsh   <= txsh << 1;
            mosi_o <= txsh[6];
            rxsh   <= rxnext;
          end
        end else begin
          if (k[0]) begin
            txsh <= txsh << 1;
            rxsh <= rxnext;
          end else begin
            mosi_o <= txsh[7];
          end
        end
      end else begin
        cnt <= cnt + 12'd1;
      end
    end else begin
      cnt   <= 12'd0;
      k     <= 4'd0;
      sck_o <= cpol;
      if (start) begin
        busy   <= 1'b1;
        txsh   <= wmem[wrd];
        mosi_o <= wmem[wrd][7];
      end
    end
  end

endmodule
