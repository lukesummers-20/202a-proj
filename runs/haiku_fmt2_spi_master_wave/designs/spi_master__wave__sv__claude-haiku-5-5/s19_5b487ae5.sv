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

  // ---------------- registers and state ----------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic        busy;
  logic [11:0] cnt;
  logic [3:0]  edge_cnt;
  logic [1:0]  bcnt;
  logic [7:0]  tx_sh, rx_sh;

  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;

  // ---------------- decoded signals ----------------
  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [11:0] hm1;
  logic        accept, wr, rd;
  logic        wfull, wempty, rfull, rempty;
  logic        wpush, wpop, rpush, rpop;
  logic        tick, last, lead;
  logic [7:0]  rx_byte;
  logic [7:0]  rd_val;

  assign spe    = spcr[6];
  assign cpol   = spcr[3];
  assign cpha   = spcr[2];
  assign rate   = {sper[7:6], spcr[1:0]};

  assign accept = cyc_i & stb_i & ~ack_o;
  assign wr     = accept & we_i;
  assign rd     = accept & ~we_i;

  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  assign wpush  = wr & (adr_i == 2'd2) & spe & ~wfull;
  assign wpop   = ~busy & ~wempty;
  assign rpush  = tick & last & ~rfull;
  assign rpop   = rd & (adr_i == 2'd2) & ~rempty;

  assign tick   = busy & (cnt == hm1);
  assign last   = (edge_cnt == 4'd15);
  assign lead   = (sck_o == cpol);
  assign rx_byte = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

  // half period in clk cycles, minus one
  always_comb begin
    case (rate)
      4'd0:    hm1 = 12'd0;
      4'd1:    hm1 = 12'd1;
      4'd2:    hm1 = 12'd3;
      4'd3:    hm1 = 12'd15;
      4'd4:    hm1 = 12'd31;
      4'd5:    hm1 = 12'd7;
      4'd6:    hm1 = 12'd63;
      4'd7:    hm1 = 12'd127;
      4'd8:    hm1 = 12'd255;
      4'd9:    hm1 = 12'd511;
      4'd10:   hm1 = 12'd1023;
      4'd11:   hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  // read mux
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr | 8'h10;
      2'd1:    rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_val = rempty ? 8'h00 : rmem[rrp];
      default: rd_val = sper;
    endcase
  end

  always_comb begin
    inta_o = spif & spcr[7];
  end

  // FIFO memories
  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wwp] <= dat_i;
    if (rpush) rmem[rwp] <= rx_byte;
  end

  // main sequential logic
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      spcr     <= 8'h10;
      sper     <= 8'h00;
      spif     <= 1'b0;
      wcol     <= 1'b0;
      busy     <= 1'b0;
      cnt      <= 12'd0;
      edge_cnt <= 4'd0;
      bcnt     <= 2'd0;
      tx_sh    <= 8'h00;
      rx_sh    <= 8'h00;
      sck_o    <= 1'b0;
      mosi_o   <= 1'b0;
      wwp      <= 2'd0;
      wrp      <= 2'd0;
      rwp      <= 2'd0;
      rrp      <= 2'd0;
      wcnt     <= 3'd0;
      rcnt     <= 3'd0;
    end else begin
      ack_o <= accept;
      if (accept) dat_o <= rd_val;

      // bus register writes
      if (wr && adr_i == 2'd0) spcr <= dat_i;
      if (wr && adr_i == 2'd3) sper <= dat_i;
      if (wr && adr_i == 2'd1) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (wr && adr_i == 2'd2 && spe && wfull) wcol <= 1'b1;

      if (!spe) begin
        // core disabled: everything cleared
        busy     <= 1'b0;
        sck_o    <= 1'b0;
        cnt      <= 12'd0;
        edge_cnt <= 4'd0;
        bcnt     <= 2'd0;
        spif     <= 1'b0;
        wcol     <= 1'b0;
        wwp      <= 2'd0;
        wrp      <= 2'd0;
        wcnt     <= 3'd0;
        rwp      <= 2'd0;
        rrp      <= 2'd0;
        rcnt     <= 3'd0;
      end else begin
        // FIFO pointers and counts
        if (wpush) wwp <= wwp + 2'd1;
        if (wpop)  wrp <= wrp + 2'd1;
        if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
        else if (!wpush && wpop) wcnt <= wcnt - 3'd1;

        if (rpush) rwp <= rwp + 2'd1;
        if (rpop)  rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (!rpush && rpop) rcnt <= rcnt - 3'd1;

        if (!busy) begin
          sck_o <= cpol;
          cnt   <= 12'd0;
          if (!wempty) begin
            busy     <= 1'b1;
            tx_sh    <= wmem[wrp];
            mosi_o   <= wmem[wrp][7];
            edge_cnt <= 4'd0;
          end
        end else begin
          if (tick) begin
            cnt      <= 12'd0;
            sck_o    <= ~sck_o;
            edge_cnt <= edge_cnt + 4'd1;
            if (!cpha) begin
              if (lead) begin
                rx_sh <= {rx_sh[6:0], miso_i};
              end else begin
                tx_sh  <= tx_sh << 1;
                mosi_o <= tx_sh[6];
              end
            end else begin
              if (lead) begin
                mosi_o <= tx_sh[7];
                tx_sh  <= tx_sh << 1;
              end else begin
                rx_sh <= {rx_sh[6:0], miso_i};
              end
            end
            if (last) begin
              busy <= 1'b0;
              if (bcnt == sper[1:0]) begin
                bcnt <= 2'd0;
                spif <= 1'b1;
              end else begin
                bcnt <= bcnt + 2'd1;
              end
            end
          end else begin
            cnt <= cnt + 12'd1;
          end
        end
      end
    end
  end

endmodule
