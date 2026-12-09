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

  // ---------------- internal signals ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;

  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  logic        busy;
  logic [3:0]  ecnt;
  logic [11:0] hcnt;
  logic [7:0]  tx_sh, rx_sh;
  logic [1:0]  cntb;

  logic        acc;
  logic        wfull, wempty, rfull, rempty;
  logic        wpush, wcolset, wpop, rpush, rpop;
  logic        cpol, cpha;
  logic [1:0]  icnt;
  logic [3:0]  code;
  logic [11:0] hlen;
  logic [7:0]  spsr;
  logic [7:0]  rdata;
  logic [7:0]  rx_byte;

  // ---------------- combinational helpers ----------------
  assign acc    = cyc_i & stb_i & ~ack_o;
  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  assign wpush    = acc & we_i & (adr_i == 2'd2) & spcr[6] & ~wfull;
  assign wcolset  = acc & we_i & (adr_i == 2'd2) & spcr[6] & wfull;
  assign wpop     = ~busy & spcr[6] & ~wempty;
  assign rpop     = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
  assign rpush    = busy & (hcnt == 12'd0) & (ecnt == 4'd15) & spcr[6];

  assign cpol   = spcr[3];
  assign cpha   = spcr[2];
  assign icnt   = sper[7:6];
  assign code   = {sper[1:0], spcr[1:0]};
  assign rx_byte = {rx_sh[6:0], miso_i};

  assign spsr = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

  always_comb begin
    case (code)
      4'd0:    hlen = 12'd1;
      4'd1:    hlen = 12'd2;
      4'd2:    hlen = 12'd4;
      4'd3:    hlen = 12'd16;
      4'd4:    hlen = 12'd32;
      4'd5:    hlen = 12'd8;
      4'd6:    hlen = 12'd64;
      4'd7:    hlen = 12'd128;
      4'd8:    hlen = 12'd256;
      4'd9:    hlen = 12'd512;
      4'd10:   hlen = 12'd1024;
      4'd11:   hlen = 12'd2048;
      default: hlen = 12'd1;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0:    rdata = spcr;
      2'd1:    rdata = spsr;
      2'd2:    rdata = rempty ? 8'h00 : rmem[rrp];
      default: rdata = sper;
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
      inta_o <= 1'b0;
      dat_o  <= 8'h00;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      wwp    <= 2'd0;
      wrp    <= 2'd0;
      wcnt   <= 3'd0;
      rwp    <= 2'd0;
      rrp    <= 2'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      ecnt   <= 4'd0;
      hcnt   <= 12'd0;
      tx_sh  <= 8'h00;
      rx_sh  <= 8'h00;
      cntb   <= 2'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spcr[7];

      // ---- bus register access ----
      if (acc & ~we_i) dat_o <= rdata;
      if (acc & we_i) begin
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
      if (wcolset) wcol <= 1'b1;

      // ---- enable / engine ----
      if (!spcr[6]) begin
        busy <= 1'b0;
        sck_o <= 1'b0;
        spif <= 1'b0;
        wcol <= 1'b0;
        cntb <= 2'd0;
      end else begin
        if (!busy) begin
          sck_o <= cpol;
          if (wpop) begin
            busy   <= 1'b1;
            ecnt   <= 4'd0;
            hcnt   <= hlen - 12'd1;
            tx_sh  <= wmem[wrp];
            mosi_o <= wmem[wrp][7];
          end
        end else if (hcnt == 12'd0) begin
          hcnt  <= hlen - 12'd1;
          sck_o <= ~sck_o;
          ecnt  <= ecnt + 4'd1;
          if (!ecnt[0]) begin
            // leading edge
            if (cpha) begin
              mosi_o <= tx_sh[7];
              tx_sh  <= tx_sh << 1;
            end
          end else begin
            // trailing edge
            rx_sh <= rx_byte;
            if (!cpha && (ecnt != 4'd15)) begin
              mosi_o <= tx_sh[6];
              tx_sh  <= tx_sh << 1;
            end
            if (ecnt == 4'd15) begin
              busy <= 1'b0;
              if (cntb == icnt) begin
                spif <= 1'b1;
                cntb <= 2'd0;
              end else begin
                cntb <= cntb + 2'd1;
              end
            end
          end
        end else begin
          hcnt <= hcnt - 12'd1;
        end
      end

      // ---- FIFO pointers and counts ----
      if (!spcr[6]) begin
        wwp  <= 2'd0;
        wrp  <= 2'd0;
        wcnt <= 3'd0;
        rwp  <= 2'd0;
        rrp  <= 2'd0;
        rcnt <= 3'd0;
      end else begin
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
        else if (wpop && !wpush) wcnt <= wcnt - 3'd1;

        if (rpush) begin
          rmem[rwp] <= rx_byte;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (rpop && !rpush) rcnt <= rcnt - 3'd1;
      end
    end
  end

endmodule
