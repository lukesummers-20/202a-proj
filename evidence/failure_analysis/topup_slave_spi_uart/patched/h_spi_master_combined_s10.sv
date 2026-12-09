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
  logic [7:0]  wmem [4];
  logic [1:0]  wwp, wrp;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [4];
  logic [1:0]  rwp, rrp;
  logic [2:0]  rcnt;
  logic        busy;
  logic [3:0]  k;
  logic [10:0] cnt;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  cntblk;

  // ---------------- combinational helpers ----------------
  logic        spe, cpol, cpha;
  logic [1:0]  icnt;
  logic [3:0]  rc;
  logic [10:0] hm1;
  logic        bus_acc, wpush, wcol_set, wf_pop, complete, rf_pop;
  logic [7:0]  rxbyte, whead, rd_val;

  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    icnt = sper[7:6];
    rc   = {sper[1:0], spcr[1:0]};

    case (rc)
      4'b0000: hm1 = 11'd0;
      4'b0001: hm1 = 11'd1;
      4'b0010: hm1 = 11'd3;
      4'b0011: hm1 = 11'd15;
      4'b0100: hm1 = 11'd31;
      4'b0101: hm1 = 11'd7;
      4'b0110: hm1 = 11'd63;
      4'b0111: hm1 = 11'd127;
      4'b1000: hm1 = 11'd255;
      4'b1001: hm1 = 11'd511;
      4'b1010: hm1 = 11'd1023;
      4'b1011: hm1 = 11'd2047;
      default: hm1 = 11'd0;
    endcase

    bus_acc  = cyc_i & stb_i & ~ack_o;
    wpush    = bus_acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
    wcol_set = bus_acc & we_i & (adr_i == 2'd2) & spe & (wcnt == 3'd4);
    wf_pop   = spe & (wcnt != 3'd0) & (~busy | ((cnt == hm1) & (k == 4'd15)));
    complete = spe & busy & (cnt == hm1) & (k == 4'd15);
    rf_pop   = bus_acc & ~we_i & (adr_i == 2'd2);
    rxbyte   = cpha ? {rxsh[6:0], miso_i} : rxsh;
    whead    = wmem[wrp];

    case (adr_i)
      2'd0:    rd_val = spcr;
      2'd1:    rd_val = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                         (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2:    rd_val = rmem[rrp];
      2'd3:    rd_val = sper;
      default: rd_val = 8'h00;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      wcnt   <= 3'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      k      <= 4'd0;
      cnt    <= 11'd0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      cntblk <= 2'd0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
    end else begin
      // ---- bus interface ----
      ack_o <= bus_acc;
      if (bus_acc) dat_o <= rd_val;
      inta_o <= spif & spcr[7];

      if (bus_acc & we_i) begin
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

      if (wcol_set) wcol <= 1'b1;

      // ---- write FIFO ----
      if (wpush) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (wf_pop) wrp <= wrp + 2'd1;
      wcnt <= wcnt + {2'b00, wpush} - {2'b00, wf_pop};

      // ---- read FIFO ----
      if (complete) begin
        rmem[rwp] <= rxbyte;
        rwp <= rwp + 2'd1;
      end
      if (rf_pop) rrp <= rrp + 2'd1;
      rcnt <= rcnt + {2'b00, complete} - {2'b00, rf_pop};

      // ---- SPI engine ----
      if (!spe) begin
        busy   <= 1'b0;
        k      <= 4'd0;
        cnt    <= 11'd0;
        cntblk <= 2'd0;
        sck_o  <= 1'b0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wcnt   <= 3'd0;
        wrp    <= 2'd0;
        wwp    <= 2'd0;
        rcnt   <= 3'd0;
        rrp    <= 2'd0;
        rwp    <= 2'd0;
      end else if (!busy) begin
        sck_o <= cpol;
        if (wf_pop) begin
          busy <= 1'b1;
          k    <= 4'd0;
          cnt  <= 11'd0;
          txsh <= whead;
          mosi_o <= whead[7];
        end
      end else if (cnt == hm1) begin
        cnt   <= 11'd0;
        sck_o <= ~sck_o;
        k     <= k + 4'd1;
        if (!k[0]) begin
          // leading edge
          if (!cpha) rxsh <= {rxsh[6:0], miso_i};
          else       mosi_o <= txsh[7];
        end else begin
          // trailing edge
          if (cpha) rxsh <= {rxsh[6:0], miso_i};
          else      mosi_o <= txsh[6];
          txsh <= {txsh[6:0], 1'b0};
        end

        if (k == 4'd15) begin
          if (cntblk == icnt) begin
            cntblk <= 2'd0;
            spif   <= 1'b1;
          end else begin
            cntblk <= cntblk + 2'd1;
          end
          if (wf_pop) begin
            k      <= 4'd0;
            txsh   <= whead;
            if (!cpha) mosi_o <= whead[7];
          end else begin
            busy <= 1'b0;
          end
        end
      end else begin
        cnt <= cnt + 11'd1;
      end
    end
  end

endmodule
