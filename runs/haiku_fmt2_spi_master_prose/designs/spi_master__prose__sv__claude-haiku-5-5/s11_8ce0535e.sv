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
  logic [7:0] spcr_q;
  logic [7:0] sper_q;
  logic       spif_q;
  logic       wcol_q;
  logic [7:0] dat_q;
  logic       ack_q;

  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wwp, wrp, rwp, rrp;
  logic [2:0] wcnt, rcnt;

  logic        busy_q;
  logic [11:0] hcnt_q;
  logic [3:0]  ecnt_q;
  logic [7:0]  txsh_q;
  logic [7:0]  rxsh_q;
  logic        mosi_q;
  logic        sck_q;
  logic [1:0]  tcnt_q;

  // ---------------- decoded control ----------------
  logic spe_q, cpol_q, cpha_q;
  assign spe_q  = spcr_q[6];
  assign cpol_q = spcr_q[3];
  assign cpha_q = spcr_q[2];

  logic acc;
  assign acc = cyc_i & stb_i & ~ack_q;

  logic bus_spcr_wr, bus_sper_wr, bus_spsr_wr, bus_spdr_wr, bus_spdr_rd;
  assign bus_spcr_wr = acc &  we_i & (adr_i == 2'd0);
  assign bus_sper_wr = acc &  we_i & (adr_i == 2'd3);
  assign bus_spsr_wr = acc &  we_i & (adr_i == 2'd1);
  assign bus_spdr_wr = acc &  we_i & (adr_i == 2'd2) & spe_q;
  assign bus_spdr_rd = acc & ~we_i & (adr_i == 2'd2);

  logic spe_nxt;
  assign spe_nxt = bus_spcr_wr ? dat_i[6] : spe_q;

  logic wfull, wempty, rfull, rempty;
  assign wfull  = (wcnt == 3'd4);
  assign wempty = (wcnt == 3'd0);
  assign rfull  = (rcnt == 3'd4);
  assign rempty = (rcnt == 3'd0);

  function automatic logic [11:0] half_of(input logic [3:0] c);
    case (c)
      4'h0: half_of = 12'd1;
      4'h1: half_of = 12'd2;
      4'h2: half_of = 12'd4;
      4'h3: half_of = 12'd16;
      4'h4: half_of = 12'd32;
      4'h5: half_of = 12'd8;
      4'h6: half_of = 12'd64;
      4'h7: half_of = 12'd128;
      4'h8: half_of = 12'd256;
      4'h9: half_of = 12'd512;
      4'hA: half_of = 12'd1024;
      4'hB: half_of = 12'd2048;
      default: half_of = 12'd1;
    endcase
  endfunction

  logic [11:0] half;
  assign half = half_of({sper_q[1:0], spcr_q[1:0]});

  logic tog;
  assign tog = busy_q & (hcnt_q == (half - 12'd1));

  logic start;
  assign start = spe_q & ~busy_q & ~wempty;

  logic wpush, wpop, rpush, rpop;
  assign wpush = bus_spdr_wr & ~wfull;
  assign wpop  = start;
  assign rpush = tog & (ecnt_q == 4'd15);
  assign rpop  = bus_spdr_rd & ~rempty;

  logic [7:0] rx_full;
  assign rx_full = {rxsh_q[6:0], miso_i};

  // ---------------- read data mux ----------------
  logic [7:0] rd_val;
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = spcr_q;
      2'd1:    rd_val = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_val = rempty ? 8'h00 : rmem[rrp];
      2'd3:    rd_val = sper_q;
      default: rd_val = 8'h00;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      dat_q   <= 8'h00;
      ack_q   <= 1'b0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      wcnt    <= 3'd0;
      rcnt    <= 3'd0;
      busy_q  <= 1'b0;
      hcnt_q  <= 12'd0;
      ecnt_q  <= 4'd0;
      txsh_q  <= 8'h00;
      rxsh_q  <= 8'h00;
      mosi_q  <= 1'b0;
      sck_q   <= 1'b0;
      tcnt_q  <= 2'd0;
    end else begin
      ack_q <= acc;

      // ---- bus register writes ----
      if (bus_spcr_wr) spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (bus_sper_wr) sper_q <= dat_i;
      if (bus_spsr_wr) begin
        if (dat_i[7]) spif_q <= 1'b0;
        if (dat_i[6]) wcol_q <= 1'b0;
      end
      if (bus_spdr_wr && wfull) wcol_q <= 1'b1;

      // ---- bus reads ----
      if (acc && !we_i) dat_q <= rd_val;

      // ---- write FIFO ----
      if (wpush) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (wpop) wrp <= wrp + 2'd1;
      wcnt <= wcnt + {2'b0, wpush} - {2'b0, wpop};

      // ---- read FIFO ----
      if (rpush) begin
        rmem[rwp] <= rx_full;
        rwp <= rwp + 2'd1;
      end
      if (rpop) rrp <= rrp + 2'd1;
      rcnt <= rcnt + {2'b0, rpush} - {2'b0, rpop};

      // ---- transfer engine ----
      if (start) begin
        busy_q <= 1'b1;
        hcnt_q <= 12'd0;
        ecnt_q <= 4'd0;
        txsh_q <= wmem[wrp];
        mosi_q <= wmem[wrp][7];
      end else if (busy_q) begin
        if (tog) begin
          hcnt_q <= 12'd0;
          ecnt_q <= ecnt_q + 4'd1;
          if (!ecnt_q[0]) begin
            // leading edge
            if (cpha_q) mosi_q <= txsh_q[7];
          end else begin
            // trailing edge
            rxsh_q <= rx_full;
            txsh_q <= txsh_q << 1;
            if (!cpha_q) mosi_q <= txsh_q[6];
          end
          if (ecnt_q == 4'd15) begin
            busy_q <= 1'b0;
            if (tcnt_q == sper_q[7:6]) begin
              tcnt_q <= 2'd0;
              spif_q <= 1'b1;
            end else begin
              tcnt_q <= tcnt_q + 2'd1;
            end
          end
        end else begin
          hcnt_q <= hcnt_q + 12'd1;
        end
      end

      // ---- SCK generation ----
      if (!busy_q) sck_q <= cpol_q;
      else if (tog) sck_q <= ~sck_q;

      // ---- disable: clear everything (takes priority) ----
      if (!spe_nxt) begin
        busy_q <= 1'b0;
        hcnt_q <= 12'd0;
        ecnt_q <= 4'd0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        wcnt   <= 3'd0;
        rcnt   <= 3'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        tcnt_q <= 2'd0;
        sck_q  <= 1'b0;
      end
    end
  end

  // ---------------- outputs ----------------
  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;
  assign inta_o = spif_q & spcr_q[7];

endmodule
