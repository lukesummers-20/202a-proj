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

  // ---------------- register decode ----------------
  logic [7:0] spcr_q, sper_q;
  logic       spe, spie, cpol, cpha;
  logic [1:0] icnt, espr, spr;

  assign spe  = spcr_q[6];
  assign spie = spcr_q[7];
  assign cpol = spcr_q[3];
  assign cpha = spcr_q[2];
  assign spr  = spcr_q[1:0];
  assign icnt = sper_q[7:6];
  assign espr = sper_q[1:0];

  // ---------------- bus access ----------------
  logic acc, wr_spcr, wr_spsr, wr_spdr, wr_sper, rd_spdr;
  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_spcr  = acc & we_i  & (adr_i == 2'd0);
  assign wr_spsr  = acc & we_i  & (adr_i == 2'd1);
  assign wr_spdr  = acc & we_i  & (adr_i == 2'd2);
  assign wr_sper  = acc & we_i  & (adr_i == 2'd3);
  assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2);

  logic spe_n;
  assign spe_n = wr_spcr ? dat_i[6] : spe;

  // ---------------- FIFOs ----------------
  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wrp, wwp, rrp, rwp;
  logic [2:0] wcnt, rcnt;
  logic wfull, wempty, rfull, rempty;
  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  // ---------------- transfer engine ----------------
  logic       busy;
  logic [3:0] ecnt;
  logic [11:0] div;
  logic       sck_r;
  logic [7:0] tx_sh, rx_sh;
  logic       spif, wcol;
  logic [1:0] xcnt;

  logic [11:0] hm1;
  logic tick, done, load, wpush, wpop, rpush, rpop, spif_set, shift_tx;
  logic [7:0] rx_next;

  always_comb begin
    case ({espr, spr})
      4'd0:    hm1 = 12'd0;     // half 1
      4'd1:    hm1 = 12'd1;     // half 2
      4'd2:    hm1 = 12'd3;     // half 4
      4'd3:    hm1 = 12'd15;    // half 16
      4'd4:    hm1 = 12'd31;    // half 32
      4'd5:    hm1 = 12'd7;     // half 8
      4'd6:    hm1 = 12'd63;    // half 64
      4'd7:    hm1 = 12'd127;   // half 128
      4'd8:    hm1 = 12'd255;   // half 256
      4'd9:    hm1 = 12'd511;   // half 512
      4'd10:   hm1 = 12'd1023;  // half 1024
      4'd11:   hm1 = 12'd2047;  // half 2048
      default: hm1 = 12'd0;
    endcase
  end

  assign tick     = busy & (div == hm1);
  assign done     = tick & (ecnt == 4'd15);
  assign load     = spe_n & ~busy & ~wempty;
  assign wpush    = wr_spdr & spe_n & ~wfull;
  assign wpop     = load;
  assign rpush    = done;
  assign rpop     = rd_spdr & ~rempty;
  assign rx_next  = {rx_sh[6:0], miso_i};
  assign spif_set = done & (xcnt == icnt);

  // tx shift: CPHA=0 shifts at trailing (odd) edges, CPHA=1 at leading (even, >0) edges
  assign shift_tx = cpha ? (~ecnt[0] & (ecnt != 4'd0)) : ecnt[0];

  assign sck_o  = sck_r;
  assign mosi_o = tx_sh[7];

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= 8'h10;
      sper_q <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      busy   <= 1'b0;
      ecnt   <= 4'd0;
      div    <= 12'd0;
      sck_r  <= 1'b0;
      tx_sh  <= 8'h00;
      rx_sh  <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      xcnt   <= 2'd0;
      wrp    <= 2'd0;
      wwp    <= 2'd0;
      wcnt   <= 3'd0;
      rrp    <= 2'd0;
      rwp    <= 2'd0;
      rcnt   <= 3'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spie;

      // bus reads
      if (acc & ~we_i) begin
        case (adr_i)
          2'd0: dat_o <= spcr_q;
          2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_o <= rmem[rrp];
          2'd3: dat_o <= sper_q;
        endcase
      end

      // bus writes to configuration registers
      if (wr_spcr) spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr_sper) sper_q <= dat_i;

      if (!spe_n) begin
        // disabled: clear FIFOs, flags, transfer state
        busy  <= 1'b0;
        ecnt  <= 4'd0;
        div   <= 12'd0;
        sck_r <= 1'b0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        xcnt  <= 2'd0;
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        wcnt  <= 3'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
        rcnt  <= 3'd0;
      end else begin
        // flags
        if (spif_set)                 spif <= 1'b1;
        else if (wr_spsr & dat_i[7])  spif <= 1'b0;

        if (wr_spdr & wfull)          wcol <= 1'b1;
        else if (wr_spsr & dat_i[6])  wcol <= 1'b0;

        if (done) begin
          if (xcnt == icnt) xcnt <= 2'd0;
          else              xcnt <= xcnt + 2'd1;
        end

        // SPI engine
        if (busy) begin
          div <= tick ? 12'd0 : (div + 12'd1);
          if (tick) begin
            sck_r <= ~sck_r;
            ecnt  <= ecnt + 4'd1;
            if (shift_tx) tx_sh <= {tx_sh[6:0], 1'b0};
            if (ecnt[0])  rx_sh <= rx_next;
            if (done)     busy  <= 1'b0;
          end
        end else begin
          div   <= 12'd0;
          sck_r <= cpol;
          if (load) begin
            busy  <= 1'b1;
            tx_sh <= wmem[wrp];
            ecnt  <= 4'd0;
          end
        end

        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        case ({wpush, wpop})
          2'b10:   wcnt <= wcnt + 3'd1;
          2'b01:   wcnt <= wcnt - 3'd1;
          default: wcnt <= wcnt;
        endcase

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_next;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        case ({rpush, rpop})
          2'b10:   rcnt <= rcnt + 3'd1;
          2'b01:   rcnt <= rcnt - 3'd1;
          default: rcnt <= rcnt;
        endcase
      end
    end
  end

endmodule
