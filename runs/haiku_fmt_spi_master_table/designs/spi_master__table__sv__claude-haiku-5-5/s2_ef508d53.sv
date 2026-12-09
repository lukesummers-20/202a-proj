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
  logic [7:0] spcr;
  logic [7:0] sper;
  logic       spif;
  logic       wcol;

  logic [7:0] wf [4];
  logic [7:0] rf [4];
  logic [1:0] wwp, wrp, rwp, rrp;
  logic [2:0] wcnt, rcnt;

  logic        busy;
  logic [11:0] hcnt;
  logic [3:0]  h;
  logic        sck_r;
  logic        mosi_r;
  logic [7:0]  txsh;
  logic [7:0]  rxsh;
  logic [1:0]  xcnt;

  // ---------------- decode ----------------
  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [11:0] hfull, hm1;
  logic [7:0]  rdmux;

  logic acc, wr_acc, rd_acc, push_w, wcol_set, pop_w, half_end, complete, pop_r;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign rate = {sper[1:0], spcr[1:0]};

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_acc   = acc & we_i;
  assign rd_acc   = acc & ~we_i;
  assign push_w   = wr_acc & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
  assign wcol_set = wr_acc & (adr_i == 2'd2) & spe & (wcnt == 3'd4);
  assign pop_w    = ~busy & spe & (wcnt != 3'd0);
  assign half_end = busy & (hcnt == hm1);
  assign complete = half_end & (h == 4'd15);
  assign pop_r    = rd_acc & (adr_i == 2'd2) & (rcnt != 3'd0);

  assign inta_o = spcr[7] & spif;
  assign sck_o  = spe & sck_r;
  assign mosi_o = mosi_r;

  // half-period in clk cycles from rate code
  always_comb begin
    case (rate)
      4'b0000: hfull = 12'd1;
      4'b0001: hfull = 12'd2;
      4'b0010: hfull = 12'd4;
      4'b0011: hfull = 12'd16;
      4'b0100: hfull = 12'd32;
      4'b0101: hfull = 12'd8;
      4'b0110: hfull = 12'd64;
      4'b0111: hfull = 12'd128;
      4'b1000: hfull = 12'd256;
      4'b1001: hfull = 12'd512;
      4'b1010: hfull = 12'd1024;
      4'b1011: hfull = 12'd2048;
      default: hfull = 12'd1;
    endcase
  end

  assign hm1 = hfull - 12'd1;

  // register read mux
  always_comb begin
    case (adr_i)
      2'd0:    rdmux = {spcr[7:6], spcr[5], 1'b1, spcr[3:0]};
      2'd1:    rdmux = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                        (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2:    rdmux = rf[rrp];
      default: rdmux = sper;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      hcnt   <= 12'd0;
      h      <= 4'd0;
      sck_r  <= 1'b0;
      mosi_r <= 1'b0;
      txsh   <= 8'd0;
      rxsh   <= 8'd0;
      xcnt   <= 2'd0;
      ack_o  <= 1'b0;
      dat_o  <= 8'd0;
    end else begin
      ack_o <= acc;

      if (rd_acc)
        dat_o <= rdmux;

      // bus writes to control registers
      if (wr_acc) begin
        case (adr_i)
          2'd0: spcr <= dat_i;
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      if (!spe) begin
        // disabled: clear everything
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        wcnt   <= 3'd0;
        rcnt   <= 3'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        busy   <= 1'b0;
        hcnt   <= 12'd0;
        h      <= 4'd0;
        sck_r  <= cpol;
        xcnt   <= 2'd0;
      end else begin
        // write FIFO
        if (push_w) begin
          wf[wwp] <= dat_i;
          wwp     <= wwp + 2'd1;
        end
        if (pop_w)
          wrp <= wrp + 2'd1;
        case ({push_w, pop_w})
          2'b10: wcnt <= wcnt + 3'd1;
          2'b01: wcnt <= wcnt - 3'd1;
          default: ;
        endcase
        if (wcol_set)
          wcol <= 1'b1;

        // read FIFO
        if (complete) begin
          rf[rwp] <= rxsh;
          rwp     <= rwp + 2'd1;
        end
        if (pop_r)
          rrp <= rrp + 2'd1;
        case ({complete, pop_r})
          2'b10: rcnt <= rcnt + 3'd1;
          2'b01: rcnt <= rcnt - 3'd1;
          default: ;
        endcase

        // transfer engine
        if (!busy) begin
          sck_r <= cpol;
          if (pop_w) begin
            busy   <= 1'b1;
            hcnt   <= 12'd0;
            h      <= 4'd0;
            sck_r  <= ~cpol;
            txsh   <= wf[wrp];
            mosi_r <= wf[wrp][7];
          end
        end else if (hcnt == hm1) begin
          hcnt <= 12'd0;
          if (h == 4'd15) begin
            // transfer complete
            busy  <= 1'b0;
            sck_r <= cpol;
            if (xcnt == sper[7:6]) begin
              xcnt <= 2'd0;
              spif <= 1'b1;
            end else begin
              xcnt <= xcnt + 2'd1;
            end
          end else begin
            h     <= h + 4'd1;
            sck_r <= ~sck_r;
            if (h[0] == 1'b0) begin
              // trailing edge: sample miso
              rxsh <= {rxsh[6:0], miso_i};
              if (!cpha) begin
                txsh   <= txsh << 1;
                mosi_r <= txsh[6];
              end
            end else begin
              // leading edge
              if (cpha) begin
                txsh   <= txsh << 1;
                mosi_r <= txsh[6];
              end
            end
          end
        end else begin
          hcnt <= hcnt + 12'd1;
        end
      end
    end
  end

endmodule
