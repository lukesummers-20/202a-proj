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
  logic        spif, wcol, ack_q, sck_r, mosi_r, active;
  logic [7:0]  dat_q;
  logic [10:0] hcnt, hlast;
  logic [3:0]  eidx;
  logic [7:0]  tx_sh, rx_sh;
  logic [1:0]  xcnt;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  // ---------------- combinational helpers ----------------
  logic       access, spe_n, cpol, cpha;
  logic       wr_spcr, wr_sper, wr_spsr, wr_spdr, rd_spdr;
  logic       start, tick, xfer_done, blk_done;
  logic       push_w, pop_w, wcol_set, rpush, rpop;
  logic [7:0] rx_next, spsr_val;
  logic [1:0] icnt;
  logic [3:0] rate;

  assign access   = cyc_i & stb_i & ~ack_q;
  assign wr_spcr  = access &  we_i & (adr_i == 2'd0);
  assign wr_sper  = access &  we_i & (adr_i == 2'd3);
  assign wr_spsr  = access &  we_i & (adr_i == 2'd1);
  assign wr_spdr  = access &  we_i & (adr_i == 2'd2);
  assign rd_spdr  = access & ~we_i & (adr_i == 2'd2);

  assign spe_n    = wr_spcr ? dat_i[6] : spcr[6];
  assign cpol     = spcr[3];
  assign cpha     = spcr[2];
  assign icnt     = sper[7:6];
  assign rate     = {sper[1:0], spcr[1:0]};

  // half-period minus one, in clk cycles
  always_comb begin
    case (rate)
      4'b0000: hlast = 11'd0;     // period 2
      4'b0001: hlast = 11'd1;     // period 4
      4'b0010: hlast = 11'd3;     // period 8
      4'b0011: hlast = 11'd15;    // period 32
      4'b0100: hlast = 11'd31;    // period 64
      4'b0101: hlast = 11'd7;     // period 16
      4'b0110: hlast = 11'd63;    // period 128
      4'b0111: hlast = 11'd127;   // period 256
      4'b1000: hlast = 11'd255;   // period 512
      4'b1001: hlast = 11'd511;   // period 1024
      4'b1010: hlast = 11'd1023;  // period 2048
      default: hlast = 11'd2047;  // period 4096
    endcase
  end

  assign start      = spe_n & ~active & (wcnt != 3'd0);
  assign tick       = active & (hcnt == hlast);
  assign xfer_done  = tick & (eidx == 4'd15);
  assign blk_done   = xfer_done & (xcnt == icnt);
  assign rx_next    = {rx_sh[6:0], miso_i};

  assign push_w    = wr_spdr & spe_n & (wcnt != 3'd4);
  assign wcol_set  = wr_spdr & spe_n & (wcnt == 3'd4);
  assign pop_w     = start;
  assign rpush     = xfer_done & spe_n;
  assign rpop      = rd_spdr & (rcnt != 3'd0);

  assign spsr_val  = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                      (rcnt == 3'd4), (rcnt == 3'd0)};

  // ---------------- outputs ----------------
  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = spif & spcr[7];
  assign sck_o  = sck_r;
  assign mosi_o = mosi_r;

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      ack_q   <= 1'b0;
      dat_q   <= 8'h00;
      sck_r   <= 1'b0;
      mosi_r  <= 1'b0;
      active  <= 1'b0;
      hcnt    <= 11'd0;
      eidx    <= 4'd0;
      tx_sh   <= 8'h00;
      rx_sh   <= 8'h00;
      xcnt    <= 2'd0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      wcnt    <= 3'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      rcnt    <= 3'd0;
    end else begin
      ack_q <= access;

      // read data mux (registered, held during ack)
      if (access & ~we_i) begin
        case (adr_i)
          2'd0:    dat_q <= spcr;
          2'd1:    dat_q <= spsr_val;
          2'd2:    dat_q <= rmem[rrp];
          default: dat_q <= sper;
        endcase
      end

      // register writes
      if (wr_spcr) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr_sper) sper <= dat_i;

      if (!spe_n) begin
        // disabled: abandon transfer, clear FIFOs, flags and counters
        active <= 1'b0;
        sck_r  <= 1'b0;
        hcnt   <= 11'd0;
        eidx   <= 4'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        xcnt   <= 2'd0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        wcnt   <= 3'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        rcnt   <= 3'd0;
      end else begin
        // ---------- transfer engine ----------
        if (!active) begin
          sck_r <= cpol;
          if (start) begin
            active <= 1'b1;
            hcnt   <= 11'd0;
            eidx   <= 4'd0;
            tx_sh  <= wmem[wrp];
            mosi_r <= wmem[wrp][7];
          end
        end else if (tick) begin
          hcnt <= 11'd0;
          sck_r <= ~sck_r;
          eidx <= eidx + 4'd1;
          if (!eidx[0]) begin
            // leading edge
            if (cpha) mosi_r <= tx_sh[7];
          end else begin
            // trailing edge: sample miso, advance bit
            rx_sh <= rx_next;
            tx_sh <= tx_sh << 1;
            if (!cpha) mosi_r <= tx_sh[6];
          end
          if (xfer_done) active <= 1'b0;
        end else begin
          hcnt <= hcnt + 11'd1;
        end

        // ---------- flags ----------
        if (blk_done)          spif <= 1'b1;
        else if (wr_spsr & dat_i[7]) spif <= 1'b0;

        if (wcol_set)          wcol <= 1'b1;
        else if (wr_spsr & dat_i[6]) wcol <= 1'b0;

        if (xfer_done) xcnt <= (xcnt == icnt) ? 2'd0 : (xcnt + 2'd1);

        // ---------- write FIFO ----------
        if (push_w) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (pop_w) wrp <= wrp + 2'd1;
        wcnt <= wcnt + {2'b00, push_w} - {2'b00, pop_w};

        // ---------- read FIFO ----------
        if (rpush) begin
          rmem[rwp] <= rx_next;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};
      end
    end
  end

endmodule
