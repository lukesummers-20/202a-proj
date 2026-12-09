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

  typedef enum logic {S_IDLE = 1'b0, S_XFER = 1'b1} state_t;
  state_t st;

  logic [7:0] spcr, sper;
  logic       spe_n;
  logic       acc, wr, rd;
  logic       cpol, cpha, spie, spe;
  logic [1:0] icnt;
  logic [3:0] rcode;
  logic [11:0] half_m1;

  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wrp, wwp, rrp, rwp;
  logic [2:0] wcnt, rcnt;
  logic       wempty, wfull, rempty, rfull;

  logic [7:0] tx_sh, rx_sh, rx_nxt;
  logic [3:0] ecnt;
  logic [11:0] hcnt;
  logic [1:0] cnt_t;
  logic       spif, wcol;
  logic       tick;
  logic [7:0] rd_mux;
  logic       wpush_ok, wpop, rpush, rpop;

  assign acc    = cyc_i & stb_i & ~ack_o;
  assign wr     = acc & we_i;
  assign rd     = acc & ~we_i;
  assign cpol   = spcr[3];
  assign cpha   = spcr[2];
  assign spe    = spcr[6];
  assign spie   = spcr[7];
  assign icnt   = sper[7:6];
  assign rcode  = {sper[1:0], spcr[1:0]};
  assign wempty = (wcnt == 3'd0);
  assign wfull  = wcnt[2];
  assign rempty = (rcnt == 3'd0);
  assign rfull  = rcnt[2];
  assign tick   = (hcnt == half_m1);
  assign rx_nxt = {rx_sh[6:0], miso_i};

  assign wpush_ok = wr && (adr_i == 2'd2) && !wfull;
  assign wpop     = (st == S_IDLE) && !wempty;
  assign rpush    = (st == S_XFER) && tick && (ecnt == 4'd15);
  assign rpop     = rd && (adr_i == 2'd2) && !rempty;

  always_comb begin
    case (rcode)
      4'd0:    half_m1 = 12'd0;
      4'd1:    half_m1 = 12'd1;
      4'd2:    half_m1 = 12'd3;
      4'd3:    half_m1 = 12'd15;
      4'd4:    half_m1 = 12'd31;
      4'd5:    half_m1 = 12'd7;
      4'd6:    half_m1 = 12'd63;
      4'd7:    half_m1 = 12'd127;
      4'd8:    half_m1 = 12'd255;
      4'd9:    half_m1 = 12'd511;
      4'd10:   half_m1 = 12'd1023;
      4'd11:   half_m1 = 12'd2047;
      default: half_m1 = 12'd0;
    endcase
  end

  always_comb begin
    spe_n = spe;
    if (wr && (adr_i == 2'd0)) spe_n = dat_i[6];
  end

  always_comb begin
    case (adr_i)
      2'd0:    rd_mux = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1:    rd_mux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_mux = rempty ? 8'h00 : rmem[rrp];
      default: rd_mux = sper;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      inta_o  <= 1'b0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      st      <= S_IDLE;
      tx_sh   <= 8'h00;
      rx_sh   <= 8'h00;
      ecnt    <= 4'd0;
      hcnt    <= 12'd0;
      cnt_t   <= 2'd0;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wrp     <= 2'd0;
      wwp     <= 2'd0;
      wcnt    <= 3'd0;
      rrp     <= 2'd0;
      rwp     <= 2'd0;
      rcnt    <= 3'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spie;
      if (acc) dat_o <= rd_mux;

      if (wr && (adr_i == 2'd0)) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (wr && (adr_i == 2'd3)) sper <= dat_i;

      if (!spe_n) begin
        // core disabled: abandon everything
        st    <= S_IDLE;
        sck_o <= 1'b0;
        hcnt  <= 12'd0;
        ecnt  <= 4'd0;
        cnt_t <= 2'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        wcnt  <= 3'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
        rcnt  <= 3'd0;
      end else begin
        // SPSR writes clear flags
        if (wr && (adr_i == 2'd1)) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end

        // SPDR write into write FIFO
        if (wr && (adr_i == 2'd2) && wfull) wcol <= 1'b1;
        if (wpush_ok) begin
          wmem[wwp] <= dat_i;
          wwp       <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        wcnt <= wcnt + {2'b00, wpush_ok} - {2'b00, wpop};

        // SPDR read from read FIFO
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush) begin
          rmem[rwp] <= rx_nxt;
          rwp       <= rwp + 2'd1;
        end
        rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

        // transfer engine
        case (st)
          S_IDLE: begin
            sck_o <= cpol;
            hcnt  <= 12'd0;
            ecnt  <= 4'd0;
            if (wpop) begin
              st <= S_XFER;
              if (cpha) begin
                tx_sh <= wmem[wrp];
              end else begin
                tx_sh  <= {wmem[wrp][6:0], 1'b0};
                mosi_o <= wmem[wrp][7];
              end
            end
          end

          S_XFER: begin
            if (tick) begin
              hcnt  <= 12'd0;
              sck_o <= ~sck_o;
              ecnt  <= ecnt + 4'd1;
              if (!ecnt[0]) begin
                // leading edge
                if (cpha) begin
                  mosi_o <= tx_sh[7];
                  tx_sh  <= {tx_sh[6:0], 1'b0};
                end
              end else begin
                // trailing edge: sample miso
                rx_sh <= rx_nxt;
                if (!cpha && (ecnt != 4'd15)) begin
                  mosi_o <= tx_sh[7];
                  tx_sh  <= {tx_sh[6:0], 1'b0};
                end
                if (ecnt == 4'd15) begin
                  st <= S_IDLE;
                  if (cnt_t == icnt) begin
                    cnt_t <= 2'd0;
                    spif  <= 1'b1;
                  end else begin
                    cnt_t <= cnt_t + 2'd1;
                  end
                end
              end
            end else begin
              hcnt <= hcnt + 12'd1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
