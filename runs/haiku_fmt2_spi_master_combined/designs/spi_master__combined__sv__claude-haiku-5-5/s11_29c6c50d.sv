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

  // ---------------- registers and state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;

  logic [7:0]  wmem [0:3];
  logic [1:0]  wrp, wrd;
  logic [2:0]  wcnt;

  logic [7:0]  rmem [0:3];
  logic [1:0]  rwp, rrd;
  logic [2:0]  rcnt;

  logic        busy;
  logic [3:0]  eidx;      // index of the sck edge within the byte (0..15)
  logic [11:0] cnt;       // clk cycles within current half period
  logic [7:0]  tx, rx;
  logic [1:0]  bcnt;      // transfers completed in current SPIF block

  // ---------------- combinational helpers ----------------
  logic        spe, cpol, cpha;
  logic [3:0]  code;
  logic [11:0] half;
  logic [2:0]  pidx;
  logic        bus_acc;
  logic        start, done;
  logic        w_push, w_wcol, r_pop;
  logic        wfull, wempty, rfull, rempty;

  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    code = {sper[1:0], spcr[1:0]};
    pidx = eidx[3:1];

    case (code)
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

    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);

    bus_acc = cyc_i & stb_i & ~ack_o;

    start  = spe & ~busy & (wcnt != 3'd0);
    done   = busy & (cnt == (half - 12'd1)) & (eidx == 4'd15);

    w_push = bus_acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    w_wcol = bus_acc & we_i & (adr_i == 2'd2) & spe & wfull;
    r_pop  = bus_acc & ~we_i & (adr_i == 2'd2) & ~rempty;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_o  <= 1'b0;
      inta_o <= 1'b0;
      dat_o  <= 8'h00;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      wrp    <= 2'd0;
      wrd    <= 2'd0;
      wcnt   <= 3'd0;
      rwp    <= 2'd0;
      rrd    <= 2'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      eidx   <= 4'd0;
      cnt    <= 12'd0;
      tx     <= 8'h00;
      rx     <= 8'h00;
      bcnt   <= 2'd0;
    end else begin
      // ---- bus interface ----
      ack_o  <= bus_acc;
      inta_o <= spif & spcr[7];

      if (bus_acc) begin
        case (adr_i)
          2'd0: begin
            dat_o <= spcr;
            if (we_i) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          end
          2'd1: begin
            dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            if (we_i) begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
          end
          2'd2: begin
            dat_o <= rmem[rrd];
            if (w_wcol) wcol <= 1'b1;
          end
          default: begin
            dat_o <= sper;
            if (we_i) sper <= dat_i;
          end
        endcase
      end

      // ---- write FIFO ----
      if (w_push) begin
        wmem[wrp] <= dat_i;
        wrp <= wrp + 2'd1;
      end
      if (start) begin
        wrd <= wrd + 2'd1;
      end
      wcnt <= wcnt + {2'b00, w_push} - {2'b00, start};

      // ---- read FIFO ----
      if (done) begin
        rmem[rwp] <= {rx[6:0], miso_i};
        rwp <= rwp + 2'd1;
      end
      if (r_pop) begin
        rrd <= rrd + 2'd1;
      end
      rcnt <= rcnt + {2'b00, done} - {2'b00, r_pop};

      // ---- transfer engine ----
      if (!busy) begin
        sck_o <= cpol;
        cnt   <= 12'd0;
        eidx  <= 4'd0;
        if (start) begin
          busy   <= 1'b1;
          tx     <= wmem[wrd];
          mosi_o <= wmem[wrd][7];
        end
      end else begin
        if (cnt == (half - 12'd1)) begin
          cnt   <= 12'd0;
          sck_o <= ~sck_o;
          eidx  <= eidx + 4'd1;
          if (!eidx[0]) begin
            // leading edge
            if (cpha) mosi_o <= tx[3'd7 - pidx];
          end else begin
            // trailing edge: sample miso
            rx <= {rx[6:0], miso_i};
            if (!cpha && (pidx != 3'd7)) mosi_o <= tx[3'd6 - pidx];
            if (eidx == 4'd15) begin
              busy <= 1'b0;
              if (bcnt == sper[7:6]) begin
                spif <= 1'b1;
                bcnt <= 2'd0;
              end else begin
                bcnt <= bcnt + 2'd1;
              end
            end
          end
        end else begin
          cnt <= cnt + 12'd1;
        end
      end

      // ---- disabled state: clear everything ----
      if (!spe) begin
        busy  <= 1'b0;
        sck_o <= 1'b0;
        cnt   <= 12'd0;
        eidx  <= 4'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bcnt  <= 2'd0;
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        wrp   <= 2'd0;
        wrd   <= 2'd0;
        rwp   <= 2'd0;
        rrd   <= 2'd0;
      end
    end
  end

endmodule
