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
  // Registers
  // ------------------------------------------------------------------
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wf_mem [0:3];
  logic [7:0]  rf_mem [0:3];
  logic [1:0]  wf_wr, wf_rd, rf_wr, rf_rd;
  logic [2:0]  wf_cnt, rf_cnt;
  logic        busy;
  logic [10:0] hcnt;
  logic [3:0]  ecnt;
  logic [7:0]  tx_sh, rx_sh;
  logic [1:0]  tcnt;
  logic        mosi_r;
  logic [10:0] half;

  // ------------------------------------------------------------------
  // Decoded signals
  // ------------------------------------------------------------------
  logic        spe, cpol, cpha, spie;
  logic [1:0]  icnt;
  assign spe  = spcr[6];
  assign spie = spcr[7];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign icnt = sper[7:6];

  logic        accept;
  logic        wf_empty, wf_full, rf_empty, rf_full;
  logic        start, tick, xfer_done;
  logic        wf_push, wf_pop, rf_push, rf_pop;
  logic [7:0]  rx_full;
  logic [7:0]  rdmux;

  assign accept   = cyc_i & stb_i & ~ack_o;
  assign wf_empty = (wf_cnt == 3'd0);
  assign wf_full  = (wf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);

  assign start     = spe & ~busy & ~wf_empty;
  assign tick      = busy & (hcnt == (half - 11'd1));
  assign xfer_done = tick & (ecnt == 4'd15);
  assign rx_full   = {rx_sh[6:0], miso_i};

  assign wf_push = accept & we_i  & (adr_i == 2'd2) & spe & ~wf_full;
  assign wf_pop  = start;
  assign rf_push = xfer_done;
  assign rf_pop  = accept & ~we_i & (adr_i == 2'd2) & ~rf_empty;

  // Half period in clk cycles from rate code {ESPR, SPR}
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'b0000: half = 11'd1;
      4'b0001: half = 11'd2;
      4'b0010: half = 11'd4;
      4'b0011: half = 11'd16;
      4'b0100: half = 11'd32;
      4'b0101: half = 11'd8;
      4'b0110: half = 11'd64;
      4'b0111: half = 11'd128;
      4'b1000: half = 11'd256;
      4'b1001: half = 11'd512;
      4'b1010: half = 11'd1024;
      4'b1011: half = 11'd2048;
      default: half = 11'd1;
    endcase
  end

  // Register read multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rdmux = {spcr[7], spcr[6], spcr[5], 1'b1, spcr[3:0]};
      2'd1:    rdmux = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rdmux = rf_mem[rf_rd];
      default: rdmux = sper;
    endcase
  end

  // ------------------------------------------------------------------
  // FIFO data memories (no reset needed)
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i) begin
    if (wf_push) wf_mem[wf_wr] <= dat_i;
    if (rf_push) rf_mem[rf_wr] <= rx_full;
  end

  // ------------------------------------------------------------------
  // Control, bus interface and SPI engine
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      wf_wr   <= 2'd0;
      wf_rd   <= 2'd0;
      rf_wr   <= 2'd0;
      rf_rd   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_cnt  <= 3'd0;
      busy    <= 1'b0;
      hcnt    <= 11'd0;
      ecnt    <= 4'd0;
      tx_sh   <= 8'd0;
      rx_sh   <= 8'd0;
      tcnt    <= 2'd0;
      mosi_r  <= 1'b0;
      sck_o   <= 1'b0;
      ack_o   <= 1'b0;
      inta_o  <= 1'b0;
      dat_o   <= 8'd0;
    end else begin
      // ---- bus acknowledge and read data ----
      ack_o  <= accept;
      inta_o <= spif & spie;
      if (accept) dat_o <= rdmux;

      // ---- register writes ----
      if (accept && we_i) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      if (!spe) begin
        // Disabled: abandon transfer, clear FIFOs, flags and counters
        busy   <= 1'b0;
        sck_o  <= 1'b0;
        hcnt   <= 11'd0;
        ecnt   <= 4'd0;
        wf_wr  <= 2'd0;
        wf_rd  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_wr  <= 2'd0;
        rf_rd  <= 2'd0;
        rf_cnt <= 3'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        tcnt   <= 2'd0;
      end else begin
        // WCOL: write to SPDR while write FIFO full
        if (accept && we_i && (adr_i == 2'd2) && wf_full) wcol <= 1'b1;

        // SPI engine
        if (busy) begin
          if (tick) begin
            sck_o <= ~sck_o;
            hcnt  <= 11'd0;
            ecnt  <= ecnt + 4'd1;
            if (ecnt[0]) begin
              // trailing edge
              rx_sh <= rx_full;
              if (!cpha) begin
                mosi_r <= tx_sh[7];
                tx_sh  <= {tx_sh[6:0], 1'b0};
              end
            end else begin
              // leading edge
              if (cpha) begin
                mosi_r <= tx_sh[7];
                tx_sh  <= {tx_sh[6:0], 1'b0};
              end
            end
            if (ecnt == 4'd15) busy <= 1'b0;
          end else begin
            hcnt <= hcnt + 11'd1;
          end
        end else begin
          sck_o <= cpol;
          hcnt  <= 11'd0;
          ecnt  <= 4'd0;
          if (start) begin
            busy <= 1'b1;
            if (cpha) begin
              tx_sh <= wf_mem[wf_rd];
            end else begin
              tx_sh  <= {wf_mem[wf_rd][6:0], 1'b0};
              mosi_r <= wf_mem[wf_rd][7];
            end
          end
        end

        // Write FIFO pointers and count
        if (wf_push) wf_wr <= wf_wr + 2'd1;
        if (wf_pop)  wf_rd <= wf_rd + 2'd1;
        wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

        // Read FIFO pointers and count
        if (rf_push) rf_wr <= rf_wr + 2'd1;
        if (rf_pop)  rf_rd <= rf_rd + 2'd1;
        rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

        // Transfer completion and SPIF block counting (set has priority)
        if (xfer_done) begin
          if (tcnt == icnt) begin
            spif <= 1'b1;
            tcnt <= 2'd0;
          end else begin
            tcnt <= tcnt + 2'd1;
          end
        end
      end
    end
  end

  assign mosi_o = mosi_r;

endmodule
