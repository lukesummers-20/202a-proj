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

  // ---------------- registers ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [1:0]  bcnt;
  logic        running;
  logic [11:0] cnt;
  logic [3:0]  ecnt;
  logic [7:0]  txs, rxs;
  logic        sck_r, mosi_r;

  // ---------------- decode / comb ----------------
  logic        spe, cpol, cpha, spie;
  logic [11:0] half;
  logic        tick, edge_is_sample, last_sample, shift_e;
  logic        acc, wpush, wcol_set, rpop, rpush, start;
  logic        wfull, wempty, rfull, rempty;
  logic [7:0]  wdout, rdout, rd;

  assign spe  = spcr[6];
  assign spie = spcr[7];
  assign cpol = spcr[3];
  assign cpha = spcr[2];

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wpush    = acc & we_i  & (adr_i == 2'd2) & spe & ~wfull;
  assign wcol_set = acc & we_i  & (adr_i == 2'd2) & spe & wfull;
  assign rpop     = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
  assign start    = ~running & spe & ~wempty;

  assign edge_is_sample = (ecnt[0] == cpha);
  assign last_sample    = (ecnt == (cpha ? 4'd15 : 4'd14));
  assign shift_e        = (ecnt[0] != cpha) && (ecnt != 4'd0);
  assign tick           = running & (cnt == (half - 12'd1));
  assign rpush          = tick & edge_is_sample & last_sample;

  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'd0:    half = 12'd1;
      4'd1:    half = 12'd2;
      4'd2:    half = 12'd4;
      4'd3:    half = 12'd16;
      4'd4:    half = 12'd32;
      4'd5:    half = 12'd8;
      4'd6:    half = 12'd64;
      4'd7:    half = 12'd128;
      4'd8:    half = 12'd256;
      4'd9:    half = 12'd512;
      4'd10:   half = 12'd1024;
      4'd11:   half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0:    rd = spcr | 8'h10;
      2'd1:    rd = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd = rdout;
      default: rd = sper;
    endcase
  end

  always_comb begin
    inta_o = spif & spie;
  end

  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;

  // ---------------- FIFOs ----------------
  spi_fifo u_wfifo (
      .clk_i (clk_i),
      .rst_i (rst_i),
      .clr   (~spe),
      .push  (wpush),
      .pop   (start),
      .din   (dat_i),
      .dout  (wdout),
      .full  (wfull),
      .empty (wempty)
  );

  spi_fifo u_rfifo (
      .clk_i (clk_i),
      .rst_i (rst_i),
      .clr   (~spe),
      .push  (rpush),
      .pop   (rpop),
      .din   ({rxs[6:0], miso_i}),
      .dout  (rdout),
      .full  (rfull),
      .empty (rempty)
  );

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      bcnt   <= 2'd0;
      running <= 1'b0;
      cnt    <= 12'd0;
      ecnt   <= 4'd0;
      txs    <= 8'd0;
      rxs    <= 8'd0;
      sck_r  <= 1'b0;
      mosi_r <= 1'b0;
      ack_o  <= 1'b0;
      dat_o  <= 8'd0;
    end else begin
      // bus acknowledge and read data
      ack_o <= acc;
      if (acc) dat_o <= rd;

      // register writes
      if (acc & we_i) begin
        case (adr_i)
          2'd0: spcr <= dat_i;
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      // status flags
      if (!spe) begin
        spif <= 1'b0;
        wcol <= 1'b0;
      end else begin
        if (acc & we_i & (adr_i == 2'd1)) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcol_set) wcol <= 1'b1;
      end

      // transfer engine (later assignments override the flag updates above)
      if (!spe) begin
        running <= 1'b0;
        sck_r   <= 1'b0;
        cnt     <= 12'd0;
        ecnt    <= 4'd0;
        bcnt    <= 2'd0;
      end else if (!running) begin
        sck_r <= cpol;
        cnt   <= 12'd0;
        ecnt  <= 4'd0;
        if (start) begin
          running <= 1'b1;
          txs     <= wdout;
          mosi_r  <= wdout[7];
        end
      end else begin
        if (tick) begin
          cnt   <= 12'd0;
          sck_r <= ~sck_r;
          ecnt  <= ecnt + 4'd1;
          if (edge_is_sample) rxs <= {rxs[6:0], miso_i};
          if (shift_e) begin
            txs    <= {txs[6:0], 1'b0};
            mosi_r <= txs[6];
          end
          if (ecnt == 4'd15) begin
            running <= 1'b0;
            if (bcnt == sper[7:6]) begin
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

endmodule

// 4-entry byte FIFO
module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
  logic [7:0] mem [0:3];
  logic [1:0] wp, rp;
  logic [2:0] count;
  logic       do_push, do_pop;

  assign full     = (count == 3'd4);
  assign empty    = (count == 3'd0);
  assign dout     = mem[rp];
  assign do_push  = push & ~full;
  assign do_pop   = pop & ~empty;

  always_ff @(posedge clk_i) begin
    if (do_push) mem[wp] <= din;
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      wp    <= 2'd0;
      rp    <= 2'd0;
      count <= 3'd0;
    end else if (clr) begin
      wp    <= 2'd0;
      rp    <= 2'd0;
      count <= 3'd0;
    end else begin
      if (do_push) wp <= wp + 2'd1;
      if (do_pop)  rp <= rp + 2'd1;
      if (do_push && !do_pop)      count <= count + 3'd1;
      else if (do_pop && !do_push) count <= count - 3'd1;
    end
  end
endmodule
