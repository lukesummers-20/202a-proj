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

  // ------------------------------------------------------------------
  // State
  // ------------------------------------------------------------------
  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q;
  logic        busy_q;
  logic [11:0] hcnt_q, half;
  logic [3:0]  ecnt_q;
  logic [7:0]  txs_q, rxs_q;
  logic [1:0]  icnt_q, wwp_q, wrp_q, rwp_q, rrp_q;
  logic [2:0]  wcnt_q, rcnt_q;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];

  // ------------------------------------------------------------------
  // Combinational helpers
  // ------------------------------------------------------------------
  logic       acc, wr_acc, rd_acc, spcr_wr, spsr_wr, spe_n, cpol, cpha;
  logic       edge_now, byte_done, sample_ev, shift_ev, start_ev;
  logic       spif_set, wcol_set, wf_push, wf_pop, rf_push, rf_pop;
  logic [7:0] rx_full, wdata_head, rd_mux;
  logic       wfull, wempty, rfull, rempty;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_acc   = acc & we_i & (adr_i == 2'd2);
  assign rd_acc   = acc & ~we_i & (adr_i == 2'd2);
  assign spcr_wr  = acc & we_i & (adr_i == 2'd0);
  assign spsr_wr  = acc & we_i & (adr_i == 2'd1);
  assign spe_n    = spcr_wr ? dat_i[6] : spcr_q[6];
  assign cpol     = spcr_q[3];
  assign cpha     = spcr_q[2];

  assign wfull    = (wcnt_q == 3'd4);
  assign wempty   = (wcnt_q == 3'd0);
  assign rfull    = (rcnt_q == 3'd4);
  assign rempty   = (rcnt_q == 3'd0);

  assign edge_now  = busy_q & (hcnt_q == 12'd0);
  assign byte_done = edge_now & (ecnt_q == 4'd15);
  assign sample_ev = (ecnt_q[0] == cpha);
  assign shift_ev  = (ecnt_q != 4'd0) & (ecnt_q[0] != cpha);
  assign rx_full   = sample_ev ? {rxs_q[6:0], miso_i} : rxs_q;

  assign start_ev   = spe_n & ~wempty & (~busy_q | byte_done);
  assign wdata_head = wmem[wrp_q];

  assign spif_set = byte_done & spe_n & (icnt_q == sper_q[7:6]);
  assign wcol_set = wr_acc & spe_n & wfull;
  assign wf_push  = wr_acc & spe_n & ~wfull;
  assign wf_pop   = start_ev;
  assign rf_push  = byte_done & spe_n;
  assign rf_pop   = rd_acc & ~rempty;

  assign inta_o = spif_q & spcr_q[7];

  // Half period in clk_i cycles from rate code {ESPR, SPR}
  always_comb begin
    case ({sper_q[1:0], spcr_q[1:0]})
      4'b0000: half = 12'd1;
      4'b0001: half = 12'd2;
      4'b0010: half = 12'd4;
      4'b0011: half = 12'd16;
      4'b0100: half = 12'd32;
      4'b0101: half = 12'd8;
      4'b0110: half = 12'd64;
      4'b0111: half = 12'd128;
      4'b1000: half = 12'd256;
      4'b1001: half = 12'd512;
      4'b1010: half = 12'd1024;
      4'b1011: half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  // Read multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd_mux = spcr_q;
      2'd1:    rd_mux = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_mux = rmem[rrp_q];
      default: rd_mux = sper_q;
    endcase
  end

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      busy_q  <= 1'b0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      hcnt_q  <= 12'd0;
      ecnt_q  <= 4'd0;
      txs_q   <= 8'd0;
      rxs_q   <= 8'd0;
      icnt_q  <= 2'd0;
      wwp_q   <= 2'd0;
      wrp_q   <= 2'd0;
      rwp_q   <= 2'd0;
      rrp_q   <= 2'd0;
      wcnt_q  <= 3'd0;
      rcnt_q  <= 3'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
    end else begin
      // Bus interface
      ack_o <= acc;
      if (acc & ~we_i) dat_o <= rd_mux;

      // Control and extension register writes (MSTR always reads 1)
      if (spcr_wr) spcr_q <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
      if (acc & we_i & (adr_i == 2'd3)) sper_q <= dat_i;

      // Status flags
      if (spsr_wr) begin
        if (dat_i[7]) spif_q <= 1'b0;
        if (dat_i[6]) wcol_q <= 1'b0;
      end
      if (wcol_set) wcol_q <= 1'b1;
      if (spif_set) spif_q <= 1'b1;

      // Write FIFO
      if (wf_push) begin
        wmem[wwp_q] <= dat_i;
        wwp_q <= wwp_q + 2'd1;
      end
      if (wf_pop) wrp_q <= wrp_q + 2'd1;
      wcnt_q <= wcnt_q + {2'b00, wf_push} - {2'b00, wf_pop};

      // Read FIFO
      if (rf_push) begin
        rmem[rwp_q] <= rx_full;
        rwp_q <= rwp_q + 2'd1;
      end
      if (rf_pop) rrp_q <= rrp_q + 2'd1;
      rcnt_q <= rcnt_q + {2'b00, rf_push} - {2'b00, rf_pop};

      // SPI engine
      if (busy_q) begin
        if (hcnt_q == 12'd0) begin
          sck_o <= cpol ^ ~ecnt_q[0];
          if (sample_ev) rxs_q <= {rxs_q[6:0], miso_i};
          if (shift_ev) begin
            txs_q  <= {txs_q[6:0], 1'b0};
            mosi_o <= txs_q[6];
          end
          if (cpha && ecnt_q==4'd0) mosi_o <= txs_q[7];
          if (ecnt_q == 4'd15) begin
            if (start_ev) begin
              txs_q  <= wdata_head;
              if (!cpha) mosi_o <= wdata_head[7];
              hcnt_q <= half - 12'd1;
              ecnt_q <= 4'd0;
            end else begin
              busy_q <= 1'b0;
            end
          end else begin
            ecnt_q <= ecnt_q + 4'd1;
            hcnt_q <= half - 12'd1;
          end
        end else begin
          hcnt_q <= hcnt_q - 12'd1;
        end
      end else begin
        sck_o <= cpol;
        if (start_ev) begin
          busy_q <= 1'b1;
          txs_q  <= wdata_head;
          mosi_o <= wdata_head[7];
          hcnt_q <= half - 12'd1;
          ecnt_q <= 4'd0;
        end
      end

      // Block counter for SPIF
      if (byte_done & spe_n)
        icnt_q <= spif_set ? 2'd0 : (icnt_q + 2'd1);

      // Disabled state overrides everything else
      if (!spe_n) begin
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        busy_q <= 1'b0;
        sck_o  <= 1'b0;
        icnt_q <= 2'd0;
        wwp_q  <= 2'd0;
        wrp_q  <= 2'd0;
        wcnt_q <= 3'd0;
        rwp_q  <= 2'd0;
        rrp_q  <= 2'd0;
        rcnt_q <= 3'd0;
      end
    end
  end

endmodule
