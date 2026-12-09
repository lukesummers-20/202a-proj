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

  // ---------------- storage ----------------
  logic [7:0]  spcr_q;
  logic [7:0]  sper_q;
  logic [7:0]  wmem [4];
  logic [7:0]  rmem [4];
  logic [2:0]  wcount;
  logic [2:0]  rcount;
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic        busy;
  logic [11:0] hcnt;
  logic [3:0]  ecnt;
  logic [7:0]  tx_sr;
  logic [7:0]  rx_sr;
  logic [1:0]  bcnt;
  logic        spif_q;
  logic        wcol_q;

  // ---------------- decoded signals ----------------
  logic        spe;
  logic        cpol;
  logic        cpha;
  logic [11:0] m1;
  logic        acc;
  logic        wfull, wempty, rfull, rempty;
  logic        toggle, last;
  logic        w_push, w_pop, r_push, r_pop;
  logic [7:0]  wdata_head;
  logic [7:0]  rx_byte;
  logic [7:0]  rd_value;

  assign spe   = spcr_q[6];
  assign cpol  = spcr_q[3];
  assign cpha  = spcr_q[2];
  assign acc   = cyc_i && stb_i && !ack_o;

  assign wfull  = (wcount == 3'd4);
  assign wempty = (wcount == 3'd0);
  assign rfull  = (rcount == 3'd4);
  assign rempty = (rcount == 3'd0);

  always_comb begin
    case ({sper_q[1:0], spcr_q[1:0]})
      4'b0000: m1 = 12'd0;
      4'b0001: m1 = 12'd1;
      4'b0010: m1 = 12'd3;
      4'b0011: m1 = 12'd15;
      4'b0100: m1 = 12'd31;
      4'b0101: m1 = 12'd7;
      4'b0110: m1 = 12'd63;
      4'b0111: m1 = 12'd127;
      4'b1000: m1 = 12'd255;
      4'b1001: m1 = 12'd511;
      4'b1010: m1 = 12'd1023;
      4'b1011: m1 = 12'd2047;
      default: m1 = 12'd2047;
    endcase
  end

  assign toggle    = busy && (hcnt == m1);
  assign last      = (ecnt == 4'd15);
  assign w_push    = acc && we_i && (adr_i == 2'd2) && spe && !wfull;
  assign w_pop     = spe && !wempty && (!busy || (toggle && last));
  assign r_push    = busy && toggle && last;
  assign r_pop     = acc && !we_i && (adr_i == 2'd2) && !rempty;
  assign wdata_head = wmem[wrp];
  assign rx_byte   = {rx_sr[6:0], miso_i};

  always_comb begin
    case (adr_i)
      2'd0:    rd_value = {spcr_q[7:5], 1'b1, spcr_q[3:0]};
      2'd1:    rd_value = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_value = rmem[rrp];
      default: rd_value = sper_q;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      ack_o   <= 1'b0;
      inta_o  <= 1'b0;
      dat_o   <= 8'h00;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      busy    <= 1'b0;
      hcnt    <= 12'd0;
      ecnt    <= 4'd0;
      tx_sr   <= 8'h00;
      rx_sr   <= 8'h00;
      bcnt    <= 2'd0;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      wcount  <= 3'd0;
      rcount  <= 3'd0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif_q & spcr_q[7];
      if (acc && !we_i) dat_o <= rd_value;

      // bus writes to SPCR / SPER
      if (acc && we_i && (adr_i == 2'd0))
        spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (acc && we_i && (adr_i == 2'd3))
        sper_q <= dat_i;

      // bus write to SPSR clears flags
      if (acc && we_i && (adr_i == 2'd1) && spe) begin
        if (dat_i[7]) spif_q <= 1'b0;
        if (dat_i[6]) wcol_q <= 1'b0;
      end

      // bus write to SPDR
      if (acc && we_i && (adr_i == 2'd2) && spe && wfull)
        wcol_q <= 1'b1;
      if (w_push) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (w_pop) wrp <= wrp + 2'd1;
      wcount <= wcount + {2'b00, w_push} - {2'b00, w_pop};

      // read FIFO
      if (r_push) begin
        rmem[rwp] <= rx_byte;
        rwp <= rwp + 2'd1;
      end
      if (r_pop) rrp <= rrp + 2'd1;
      rcount <= rcount + {2'b00, r_push} - {2'b00, r_pop};

      // transfer engine
      if (spe) begin
        if (!busy) begin
          sck_o <= cpol;
          if (w_pop) begin
            busy  <= 1'b1;
            ecnt  <= 4'd0;
            hcnt  <= 12'd0;
            if (cpha) begin
              tx_sr <= wdata_head;
            end else begin
              tx_sr  <= {wdata_head[6:0], 1'b0};
              mosi_o <= wdata_head[7];
            end
          end
        end else begin
          if (toggle) begin
            hcnt  <= 12'd0;
            ecnt  <= ecnt + 4'd1;
            sck_o <= ~sck_o;
            if (!ecnt[0]) begin
              // leading edge
              if (cpha) begin
                mosi_o <= tx_sr[7];
                tx_sr  <= {tx_sr[6:0], 1'b0};
              end
            end else begin
              // trailing edge: sample miso
              rx_sr <= rx_byte;
              if (!cpha && !last) begin
                mosi_o <= tx_sr[7];
                tx_sr  <= {tx_sr[6:0], 1'b0};
              end
            end
            if (last) begin
              // byte complete
              if (bcnt == sper_q[7:6]) begin
                spif_q <= 1'b1;
                bcnt   <= 2'd0;
              end else begin
                bcnt <= bcnt + 2'd1;
              end
              if (w_pop) begin
                // back-to-back transfer
                ecnt <= 4'd0;
                if (cpha) begin
                  tx_sr <= wdata_head;
                end else begin
                  tx_sr  <= {wdata_head[6:0], 1'b0};
                  mosi_o <= wdata_head[7];
                end
              end else begin
                busy <= 1'b0;
              end
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end
      end else begin
        // disabled: reset core state (overrides above)
        busy   <= 1'b0;
        ecnt   <= 4'd0;
        hcnt   <= 12'd0;
        bcnt   <= 2'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        wcount <= 3'd0;
        rcount <= 3'd0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        sck_o  <= 1'b0;
      end
    end
  end

endmodule
