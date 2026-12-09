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

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  logic        busy;
  logic [4:0]  k;
  logic [11:0] hcnt;
  logic [7:0]  tx_sr, rx_sr;
  logic        sck_r;
  logic [1:0]  bcnt;

  logic        spe, cpol, cpha;
  logic [3:0]  code;
  logic [11:0] hlast;
  logic        acc, wr_acc, rd_acc, wpush, wcol_set, start, rpop, ev, rpush;
  logic [7:0]  spsr;
  logic [7:0]  rbyte;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign code = {sper[1:0], spcr[1:0]};

  // half period minus one, in clk cycles
  always_comb begin
    case (code)
      4'd0:    hlast = 12'd0;
      4'd1:    hlast = 12'd1;
      4'd2:    hlast = 12'd3;
      4'd3:    hlast = 12'd15;
      4'd4:    hlast = 12'd31;
      4'd5:    hlast = 12'd7;
      4'd6:    hlast = 12'd63;
      4'd7:    hlast = 12'd127;
      4'd8:    hlast = 12'd255;
      4'd9:    hlast = 12'd511;
      4'd10:   hlast = 12'd1023;
      4'd11:   hlast = 12'd2047;
      default: hlast = 12'd2047;
    endcase
  end

  always_comb begin
    acc      = cyc_i && stb_i && !ack_o;
    wr_acc   = acc && we_i;
    rd_acc   = acc && !we_i;
    wpush    = wr_acc && (adr_i == 2'd2) && spe && (wcnt != 3'd4);
    wcol_set = wr_acc && (adr_i == 2'd2) && spe && (wcnt == 3'd4);
    start    = !busy && spe && (wcnt != 3'd0);
    rpop     = rd_acc && (adr_i == 2'd2);
    ev       = busy && (hcnt == hlast);
    rpush    = ev && (k == 5'd15);
    rbyte    = {rx_sr[6:0], miso_i};
    spsr     = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                (rcnt == 3'd4), (rcnt == 3'd0)};
  end

  assign sck_o  = sck_r & spe;
  assign mosi_o = tx_sr[7];
  assign inta_o = spif & spcr[7];

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr  <= 8'h10;
      sper  <= 8'h00;
      ack_o <= 1'b0;
      dat_o <= 8'h00;
      spif  <= 1'b0;
      wcol  <= 1'b0;
      wwp   <= 2'd0;
      wrp   <= 2'd0;
      rwp   <= 2'd0;
      rrp   <= 2'd0;
      wcnt  <= 3'd0;
      rcnt  <= 3'd0;
      busy  <= 1'b0;
      k     <= 5'd0;
      hcnt  <= 12'd0;
      tx_sr <= 8'h00;
      rx_sr <= 8'h00;
      sck_r <= 1'b0;
      bcnt  <= 2'd0;
    end else begin
      ack_o <= acc;

      // bus register access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_o <= spcr;
            2'd1: dat_o <= spsr;
            2'd2: dat_o <= rmem[rrp];
            2'd3: dat_o <= sper;
            default: ;
          endcase
        end
      end

      if (!spe) begin
        // core disabled: clear everything
        busy  <= 1'b0;
        sck_r <= 1'b0;
        hcnt  <= 12'd0;
        k     <= 5'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        wcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        rcnt  <= 3'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bcnt  <= 2'd0;
      end else begin
        // write FIFO
        wcnt <= wcnt + {2'b0, wpush} - {2'b0, start};
        rcnt <= rcnt + {2'b0, rpush} - {2'b0, rpop};
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wcol_set) wcol <= 1'b1;

        // read FIFO
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush) begin
          rmem[rwp] <= rbyte;
          rwp <= rwp + 2'd1;
        end

        // transfer engine
        if (!busy) begin
          sck_r <= cpol;
          if (start) begin
            busy  <= 1'b1;
            k     <= 5'd0;
            hcnt  <= 12'd0;
            tx_sr <= wmem[wrp];
            wrp   <= wrp + 2'd1;
          end
        end else begin
          hcnt <= hcnt + 12'd1;
          if (ev) begin
            hcnt <= 12'd0;
            sck_r <= ~sck_r;
            k <= k + 5'd1;
            if (k[0]) rx_sr <= rbyte;
            if (cpha ? (!k[0] && (k != 5'd0)) : k[0])
              tx_sr <= {tx_sr[6:0], 1'b0};
            if (k == 5'd15) busy <= 1'b0;
          end
        end

        // completion: SPIF block counting
        if (rpush) begin
          if (bcnt == sper[7:6]) begin
            bcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end
      end
    end
  end

endmodule
