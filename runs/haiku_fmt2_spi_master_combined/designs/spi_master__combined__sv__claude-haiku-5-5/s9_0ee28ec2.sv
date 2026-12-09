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
  logic [1:0]  bcnt;
  logic        ack_q, inta_q;
  logic [7:0]  dat_q;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wrp, wwp, rrp, rwp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [11:0] hcnt;
  logic [3:0]  ecnt;
  logic [7:0]  txsh, rxsh;
  logic        sck_q, mosi_q;

  // ---------------- helpers ----------------
  function automatic logic [11:0] half_lim(input logic [3:0] r);
    case (r)
      4'b0000: half_lim = 12'd0;     // period 2
      4'b0001: half_lim = 12'd1;     // period 4
      4'b0010: half_lim = 12'd3;     // period 8
      4'b0011: half_lim = 12'd15;    // period 32
      4'b0100: half_lim = 12'd31;    // period 64
      4'b0101: half_lim = 12'd7;     // period 16
      4'b0110: half_lim = 12'd63;    // period 128
      4'b0111: half_lim = 12'd127;   // period 256
      4'b1000: half_lim = 12'd255;   // period 512
      4'b1001: half_lim = 12'd511;   // period 1024
      4'b1010: half_lim = 12'd1023;  // period 2048
      4'b1011: half_lim = 12'd2047;  // period 4096
      default: half_lim = 12'd0;
    endcase
  endfunction

  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [11:0] hlim;
  logic        acc, wr, rd, clr, wpush, wcol_set, wstart, rpop, tick, cpl;
  logic [7:0]  rx_byte;

  assign spe     = spcr[6];
  assign cpol    = spcr[3];
  assign cpha    = spcr[2];
  assign rate    = {sper[1:0], spcr[1:0]};
  assign hlim    = half_lim(rate);
  assign acc     = cyc_i & stb_i & ~ack_q;
  assign wr      = acc & we_i;
  assign rd      = acc & ~we_i;
  assign clr     = ~spe | (wr & (adr_i == 2'd0) & ~dat_i[6]);
  assign wpush   = wr & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
  assign wcol_set = wr & (adr_i == 2'd2) & spe & (wcnt == 3'd4);
  assign wstart  = spe & ~busy & (wcnt != 3'd0);
  assign rpop    = rd & (adr_i == 2'd2) & (rcnt != 3'd0);
  assign tick    = busy & (hcnt == hlim);
  assign cpl     = tick & (ecnt == 4'd15);
  assign rx_byte = cpha ? {rxsh[6:0], miso_i} : rxsh;

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      bcnt   <= 2'd0;
      ack_q  <= 1'b0;
      inta_q <= 1'b0;
      dat_q  <= 8'h00;
      wrp    <= 2'd0;
      wwp    <= 2'd0;
      rrp    <= 2'd0;
      rwp    <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      busy   <= 1'b0;
      hcnt   <= 12'd0;
      ecnt   <= 4'd0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      sck_q  <= 1'b0;
      mosi_q <= 1'b0;
    end else begin
      ack_q  <= acc;
      inta_q <= spif & spcr[7];

      // control and extension registers
      if (wr && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr && adr_i == 2'd3) sper <= dat_i;

      // read data
      if (rd) begin
        case (adr_i)
          2'd0: dat_q <= spcr;
          2'd1: dat_q <= {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                          (rcnt == 3'd4), (rcnt == 3'd0)};
          2'd2: dat_q <= rmem[rrp];
          default: dat_q <= sper;
        endcase
      end

      if (clr) begin
        // disabled (or disabling): clear FIFOs, flags, transfer state
        wcnt  <= 3'd0;
        rcnt  <= 3'd0;
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bcnt  <= 2'd0;
        busy  <= 1'b0;
        hcnt  <= 12'd0;
        ecnt  <= 4'd0;
        sck_q <= 1'b0;
      end else begin
        // SPSR writes clear flags
        if (wr && adr_i == 2'd1) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcol_set) wcol <= 1'b1;

        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp       <= wwp + 2'd1;
        end
        wcnt <= wcnt + {2'b0, wpush} - {2'b0, wstart};

        // read FIFO
        if (cpl) begin
          rmem[rwp] <= rx_byte;
          rwp       <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        rcnt <= rcnt + {2'b0, cpl} - {2'b0, rpop};

        // transfer engine
        if (!busy) begin
          sck_q <= cpol;
          if (wstart) begin
            busy  <= 1'b1;
            hcnt  <= 12'd0;
            ecnt  <= 4'd0;
            wrp   <= wrp + 2'd1;
            if (cpha) begin
              txsh   <= wmem[wrp];
            end else begin
              mosi_q <= wmem[wrp][7];
              txsh   <= {wmem[wrp][6:0], 1'b0};
            end
          end
        end else begin
          if (tick) begin
            hcnt  <= 12'd0;
            sck_q <= ~sck_q;
            ecnt  <= ecnt + 4'd1;
            // sample miso
            if ((!cpha && !ecnt[0]) || (cpha && ecnt[0]))
              rxsh <= {rxsh[6:0], miso_i};
            // drive mosi
            if ((!cpha && ecnt[0]) || (cpha && !ecnt[0])) begin
              mosi_q <= txsh[7];
              txsh   <= {txsh[6:0], 1'b0};
            end
            if (cpl) begin
              busy <= 1'b0;
              if (bcnt == sper[7:6]) begin
                bcnt <= 2'd0;
                spif <= 1'b1;
              end else begin
                bcnt <= bcnt + 2'd1;
              end
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end
      end
    end
  end

endmodule
