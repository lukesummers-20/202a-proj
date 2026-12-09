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

  typedef enum logic {IDLE = 1'b0, XFER = 1'b1} xstate_t;
  xstate_t xst;

  logic [7:0]  spcr_q, sper_q;
  logic        ack_q, inta_q, sck_q, mosi_q;
  logic [7:0]  dat_q;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic [7:0]  tx_sh, rx_sh;
  logic [3:0]  ecnt;
  logic [11:0] hcnt;
  logic [1:0]  blk;
  logic        spif_q, wcol_q;

  logic        spe, cpha, cpol;
  logic [3:0]  rc;
  logic [11:0] hmax;
  logic [1:0]  icnt;
  logic        acc, wr_spdr, wpush, wcol_set, rpop, start, tick, done, rpush;
  logic        sample_ev, out_ev;
  logic [7:0]  rx_next;
  logic [7:0]  rd_val;
  logic        wempty, wfull, rempty, rfull;

  assign spe    = spcr_q[6];
  assign cpha   = spcr_q[2];
  assign cpol   = spcr_q[3];
  assign rc     = {sper_q[1:0], spcr_q[1:0]};
  assign icnt   = sper_q[7:6];

  assign wempty = (wcnt == 3'd0);
  assign wfull  = (wcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);

  assign acc      = cyc_i & stb_i & ~ack_q;
  assign wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
  assign wpush    = wr_spdr & ~wfull;
  assign wcol_set = wr_spdr & wfull;
  assign rpop     = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
  assign start    = spe & (xst == IDLE) & ~wempty;

  assign sample_ev = cpha ? ecnt[0] : ~ecnt[0];
  assign out_ev    = cpha ? ~ecnt[0] : ecnt[0];
  assign tick      = (xst == XFER) & (hcnt == hmax);
  assign done      = tick & (ecnt == 4'd15);
  assign rpush     = done & ~rfull;
  assign rx_next   = sample_ev ? {rx_sh[6:0], miso_i} : rx_sh;

  // half period in clk cycles, minus one
  always_comb begin
    case (rc)
      4'b0000: hmax = 12'd0;
      4'b0001: hmax = 12'd1;
      4'b0010: hmax = 12'd3;
      4'b0011: hmax = 12'd15;
      4'b0100: hmax = 12'd31;
      4'b0101: hmax = 12'd7;
      4'b0110: hmax = 12'd63;
      4'b0111: hmax = 12'd127;
      4'b1000: hmax = 12'd255;
      4'b1001: hmax = 12'd511;
      4'b1010: hmax = 12'd1023;
      4'b1011: hmax = 12'd2047;
      default: hmax = 12'd0;
    endcase
  end

  // read data multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr_q;
      2'd1:    rd_val = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_val = rmem[rrp];
      default: rd_val = sper_q;
    endcase
  end

  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      ack_q   <= 1'b0;
      inta_q  <= 1'b0;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
      dat_q   <= 8'h00;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      wcnt    <= 3'd0;
      rcnt    <= 3'd0;
      tx_sh   <= 8'h00;
      rx_sh   <= 8'h00;
      ecnt    <= 4'd0;
      hcnt    <= 12'd0;
      blk     <= 2'd0;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      xst     <= IDLE;
    end else begin
      ack_q  <= acc;
      inta_q <= spif_q & spcr_q[7];
      if (acc) dat_q <= rd_val;

      // bus writes
      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: sper_q <= dat_i;
          default: ;
        endcase
      end

      // FIFO data movement
      if (wpush) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (rpop) rrp <= rrp + 2'd1;
      if (rpush) begin
        rmem[rwp] <= rx_next;
        rwp <= rwp + 2'd1;
      end
      if (wpush && !start)      wcnt <= wcnt + 3'd1;
      else if (!wpush && start) wcnt <= wcnt - 3'd1;
      if (rpush && !rpop)       rcnt <= rcnt + 3'd1;
      else if (!rpush && rpop)  rcnt <= rcnt - 3'd1;

      // write collision
      if (wcol_set) wcol_q <= 1'b1;

      // core engine
      if (!spe) begin
        xst    <= IDLE;
        ecnt   <= 4'd0;
        hcnt   <= 12'd0;
        blk    <= 2'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        wcnt   <= 3'd0;
        rcnt   <= 3'd0;
        sck_q  <= 1'b0;
      end else begin
        if (xst == IDLE) begin
          sck_q <= cpol;
          hcnt  <= 12'd0;
          ecnt  <= 4'd0;
          if (!wempty) begin
            xst <= XFER;
            wrp <= wrp + 2'd1;
            if (!cpha) begin
              mosi_q <= wmem[wrp][7];
              tx_sh  <= {wmem[wrp][6:0], 1'b0};
            end else begin
              tx_sh <= wmem[wrp];
            end
          end
        end else begin
          if (tick) begin
            hcnt  <= 12'd0;
            sck_q <= ~sck_q;
            ecnt  <= ecnt + 4'd1;
            rx_sh <= rx_next;
            if (out_ev) begin
              mosi_q <= tx_sh[7];
              tx_sh  <= {tx_sh[6:0], 1'b0};
            end
            if (done) begin
              xst <= IDLE;
              if (blk == icnt) begin
                blk    <= 2'd0;
                spif_q <= 1'b1;
              end else begin
                blk <= blk + 2'd1;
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
