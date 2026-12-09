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

  // Half period (in clk_i cycles) for rate code {ESPR, SPR}
  function automatic logic [11:0] half_of(input logic [3:0] code);
    case (code)
      4'b0000: half_of = 12'd1;
      4'b0001: half_of = 12'd2;
      4'b0010: half_of = 12'd4;
      4'b0011: half_of = 12'd16;
      4'b0100: half_of = 12'd32;
      4'b0101: half_of = 12'd8;
      4'b0110: half_of = 12'd64;
      4'b0111: half_of = 12'd128;
      4'b1000: half_of = 12'd256;
      4'b1001: half_of = 12'd512;
      4'b1010: half_of = 12'd1024;
      4'b1011: half_of = 12'd2048;
      default: half_of = 12'd1;
    endcase
  endfunction

  // Registers
  logic [7:0] spcr_q;
  logic [7:0] sper_q;
  logic       spif_q;
  logic       wcol_q;
  logic [1:0] tcnt_q;

  // FIFOs
  logic [7:0] wf_mem [0:3];
  logic [7:0] rf_mem [0:3];
  logic [1:0] wf_wp_q, wf_rp_q, rf_wp_q, rf_rp_q;
  logic [2:0] wf_cnt_q, rf_cnt_q;

  // Transfer engine
  logic        busy_q;
  logic [11:0] hcnt_q;
  logic [3:0]  ecnt_q;
  logic        sck_q;
  logic [7:0]  sh_tx_q;
  logic [6:0]  sh_rx_q;

  // Combinational helpers
  logic        spe, cpol, cpha;
  logic [3:0]  rate;
  logic [1:0]  icnt;
  logic [11:0] half_m1;
  logic        acc, wr, rd;
  logic        wf_full, wf_empty, rf_full, rf_empty;
  logic        wf_push, wf_pop, rf_push, rf_pop;
  logic        start, edge_ev, last_edge, shift_ev, trail_ev;
  logic [7:0]  rx_byte;

  always_comb begin
    spe     = spcr_q[6];
    cpol    = spcr_q[3];
    cpha    = spcr_q[2];
    rate    = {sper_q[1:0], spcr_q[1:0]};
    icnt    = sper_q[7:6];
    half_m1 = half_of(rate) - 12'd1;

    acc = cyc_i && stb_i && !ack_o;
    wr  = acc && we_i;
    rd  = acc && !we_i;

    wf_full  = (wf_cnt_q == 3'd4);
    wf_empty = (wf_cnt_q == 3'd0);
    rf_full  = (rf_cnt_q == 3'd4);
    rf_empty = (rf_cnt_q == 3'd0);

    start     = !busy_q && spe && !wf_empty;
    edge_ev   = busy_q && (hcnt_q == half_m1);
    trail_ev  = edge_ev && ecnt_q[0];
    last_edge = edge_ev && (ecnt_q == 4'd15);
    shift_ev  = cpha ? (ecnt_q != 4'd0 && !ecnt_q[0]) : ecnt_q[0];

    wf_push = wr && (adr_i == 2'd2) && spe && !wf_full;
    wf_pop  = start;
    rf_push = last_edge;
    rf_pop  = rd && (adr_i == 2'd2) && spe && !rf_empty;

    rx_byte = {sh_rx_q, miso_i};

    mosi_o = sh_tx_q[7];
    sck_o  = sck_q & spe;
    inta_o = spif_q & spcr_q[7];
  end

  // FIFO storage (no reset needed; counts govern validity)
  always_ff @(posedge clk_i) begin
    if (wf_push) wf_mem[wf_wp_q] <= dat_i;
    if (rf_push) rf_mem[rf_wp_q] <= rx_byte;
  end

  // Control, bus and engine logic
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q   <= 8'h10;
      sper_q   <= 8'h00;
      spif_q   <= 1'b0;
      wcol_q   <= 1'b0;
      tcnt_q   <= 2'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      wf_wp_q  <= 2'd0;
      wf_rp_q  <= 2'd0;
      wf_cnt_q <= 3'd0;
      rf_wp_q  <= 2'd0;
      rf_rp_q  <= 2'd0;
      rf_cnt_q <= 3'd0;
      busy_q   <= 1'b0;
      hcnt_q   <= 12'd0;
      ecnt_q   <= 4'd0;
      sck_q    <= 1'b0;
      sh_tx_q  <= 8'h00;
      sh_rx_q  <= 7'h00;
    end else begin
      ack_o <= acc;

      // Bus reads
      if (rd) begin
        case (adr_i)
          2'd0:    dat_o <= {spcr_q[7:5], 1'b1, spcr_q[3:0]};
          2'd1:    dat_o <= {spif_q, wcol_q, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
          2'd2:    dat_o <= rf_mem[rf_rp_q];
          default: dat_o <= sper_q;
        endcase
      end

      // Bus writes to registers
      if (wr) begin
        case (adr_i)
          2'd0: spcr_q <= dat_i;
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: sper_q <= dat_i;
          default: ;
        endcase
      end

      if (!spe) begin
        // Disabled: abandon transfer, clear FIFOs, flags and count
        busy_q   <= 1'b0;
        sck_q    <= 1'b0;
        hcnt_q   <= 12'd0;
        ecnt_q   <= 4'd0;
        spif_q   <= 1'b0;
        wcol_q   <= 1'b0;
        tcnt_q   <= 2'd0;
        wf_wp_q  <= 2'd0;
        wf_rp_q  <= 2'd0;
        wf_cnt_q <= 3'd0;
        rf_wp_q  <= 2'd0;
        rf_rp_q  <= 2'd0;
        rf_cnt_q <= 3'd0;
      end else begin
        // Write collision
        if (wr && (adr_i == 2'd2) && wf_full) wcol_q <= 1'b1;

        // Write FIFO
        if (wf_push) wf_wp_q <= wf_wp_q + 2'd1;
        if (wf_pop)  wf_rp_q <= wf_rp_q + 2'd1;
        if (wf_push && !wf_pop)      wf_cnt_q <= wf_cnt_q + 3'd1;
        else if (!wf_push && wf_pop) wf_cnt_q <= wf_cnt_q - 3'd1;

        // Read FIFO
        if (rf_push) rf_wp_q <= rf_wp_q + 2'd1;
        if (rf_pop)  rf_rp_q <= rf_rp_q + 2'd1;
        if (rf_push && !rf_pop)      rf_cnt_q <= rf_cnt_q + 3'd1;
        else if (!rf_push && rf_pop) rf_cnt_q <= rf_cnt_q - 3'd1;

        // Transfer engine
        if (busy_q) begin
          if (edge_ev) begin
            hcnt_q <= 12'd0;
            sck_q  <= ~sck_q;
            ecnt_q <= ecnt_q + 4'd1;
            if (trail_ev)
              sh_rx_q <= {sh_rx_q[5:0], miso_i};
            if (shift_ev)
              sh_tx_q <= {sh_tx_q[6:0], 1'b0};
            if (ecnt_q == 4'd15)
              busy_q <= 1'b0;
          end else begin
            hcnt_q <= hcnt_q + 12'd1;
          end
        end else if (start) begin
          busy_q  <= 1'b1;
          hcnt_q  <= 12'd0;
          ecnt_q  <= 4'd0;
          sh_tx_q <= wf_mem[wf_rp_q];
        end else begin
          hcnt_q <= 12'd0;
          ecnt_q <= 4'd0;
          sck_q  <= cpol;
        end

        // Block counting for SPIF (set has priority over bus clear)
        if (last_edge) begin
          if (tcnt_q == icnt) begin
            spif_q <= 1'b1;
            tcnt_q <= 2'd0;
          end else begin
            tcnt_q <= tcnt_q + 2'd1;
          end
        end
      end
    end
  end

endmodule
