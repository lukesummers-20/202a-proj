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

  // ---------------------------------------------------------------
  // Helper: half period minus one, from the 4-bit rate code
  // ---------------------------------------------------------------
  function automatic logic [11:0] half_m1 (input logic [3:0] code);
    case (code)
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
  endfunction

  // ---------------------------------------------------------------
  // State
  // ---------------------------------------------------------------
  logic [7:0]  spcr_q;
  logic [7:0]  sper_q;
  logic        spif_q;
  logic        wcol_q;
  logic [7:0]  tx_q;
  logic [7:0]  rx_q;
  logic        busy_q;
  logic [3:0]  e_q;       // index of the next sck edge within a byte (0..15)
  logic [11:0] hcnt_q;    // clk cycles remaining in the current half period
  logic [1:0]  bcnt_q;    // transfers completed in current SPIF block

  logic [7:0] wmem_q [0:3];
  logic [1:0] wwp_q, wrp_q;
  logic [2:0] wcnt_q;

  logic [7:0] rmem_q [0:3];
  logic [1:0] rwp_q, rrp_q;
  logic [2:0] rcnt_q;

  // ---------------------------------------------------------------
  // Decode
  // ---------------------------------------------------------------
  logic       spe, cpol, cpha;
  logic [1:0] icnt;
  logic [3:0] code;
  logic [11:0] hm1;
  logic       accept, wr_push, wr_coll, rd_pop, start, fire, xdone;
  logic [7:0] rx_new;

  assign spe    = spcr_q[6];
  assign cpol   = spcr_q[3];
  assign cpha   = spcr_q[2];
  assign icnt   = sper_q[7:6];
  assign code   = {sper_q[1:0], spcr_q[1:0]};
  assign hm1    = half_m1(code);

  assign accept  = cyc_i & stb_i & ~ack_o;
  assign wr_push = accept & we_i & (adr_i == 2'd2) & spe & (wcnt_q != 3'd4);
  assign wr_coll = accept & we_i & (adr_i == 2'd2) & spe & (wcnt_q == 3'd4);
  assign rd_pop  = accept & ~we_i & (adr_i == 2'd2) & (rcnt_q != 3'd0);

  assign start  = spe & ~busy_q & (wcnt_q != 3'd0);
  assign fire   = busy_q & (hcnt_q == 12'd0);
  assign xdone  = fire & (e_q == 4'd15);
  assign rx_new = {rx_q[6:0], miso_i};

  assign mosi_o = tx_q[7];

  // ---------------------------------------------------------------
  // Sequential logic
  // ---------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      inta_o  <= 1'b0;
      sck_o   <= 1'b0;
      tx_q    <= 8'h00;
      rx_q    <= 8'h00;
      busy_q  <= 1'b0;
      e_q     <= 4'd0;
      hcnt_q  <= 12'd0;
      bcnt_q  <= 2'd0;
      wwp_q   <= 2'd0;
      wrp_q   <= 2'd0;
      wcnt_q  <= 3'd0;
      rwp_q   <= 2'd0;
      rrp_q   <= 2'd0;
      rcnt_q  <= 3'd0;
    end else begin
      ack_o  <= accept;
      inta_o <= spif_q & spcr_q[7];

      // ---------------- bus register access ----------------
      if (accept) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr_q <= {dat_i[7], dat_i[6], dat_i[5], 1'b1, dat_i[3:0]};
            2'd3: sper_q <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            2'd0: dat_o <= spcr_q;
            2'd1: dat_o <= {spif_q, wcol_q, 2'b00,
                            (wcnt_q == 3'd4), (wcnt_q == 3'd0),
                            (rcnt_q == 3'd4), (rcnt_q == 3'd0)};
            2'd2: dat_o <= rmem_q[rrp_q];
            2'd3: dat_o <= sper_q;
          endcase
        end
      end

      // ---------------- SPIF / WCOL flags ----------------
      if (!spe) begin
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
      end else begin
        if (xdone && (bcnt_q == icnt))
          spif_q <= 1'b1;
        else if (accept & we_i & (adr_i == 2'd1) & dat_i[7])
          spif_q <= 1'b0;

        if (wr_coll)
          wcol_q <= 1'b1;
        else if (accept & we_i & (adr_i == 2'd1) & dat_i[6])
          wcol_q <= 1'b0;
      end

      // ---------------- disabled state ----------------
      if (!spe) begin
        busy_q <= 1'b0;
        sck_o  <= 1'b0;
        bcnt_q <= 2'd0;
        wwp_q  <= 2'd0;
        wrp_q  <= 2'd0;
        wcnt_q <= 3'd0;
        rwp_q  <= 2'd0;
        rrp_q  <= 2'd0;
        rcnt_q <= 3'd0;
      end else begin
        // ---- write FIFO ----
        if (wr_push) begin
          wmem_q[wwp_q] <= dat_i;
          wwp_q <= wwp_q + 2'd1;
        end
        if (start)
          wrp_q <= wrp_q + 2'd1;
        if (wr_push && !start)
          wcnt_q <= wcnt_q + 3'd1;
        else if (start && !wr_push)
          wcnt_q <= wcnt_q - 3'd1;

        // ---- read FIFO ----
        if (xdone) begin
          rmem_q[rwp_q] <= rx_new;
          rwp_q <= rwp_q + 2'd1;
        end
        if (rd_pop)
          rrp_q <= rrp_q + 2'd1;
        if (xdone && !rd_pop)
          rcnt_q <= rcnt_q + 3'd1;
        else if (rd_pop && !xdone)
          rcnt_q <= rcnt_q - 3'd1;

        // ---- transfer engine ----
        if (!busy_q) begin
          sck_o <= cpol;
          if (start) begin
            busy_q <= 1'b1;
            e_q    <= 4'd0;
            hcnt_q <= hm1;
            tx_q   <= wmem_q[wrp_q];
          end
        end else if (hcnt_q != 12'd0) begin
          hcnt_q <= hcnt_q - 12'd1;
        end else begin
          // this clock edge produces sck edge number e_q
          hcnt_q <= hm1;
          sck_o  <= ~sck_o;
          e_q    <= e_q + 4'd1;

          // receive: sample miso at trailing edges (odd edge index)
          if (e_q[0])
            rx_q <= rx_new;

          // transmit: shift the next bit out
          if (cpha) begin
            if (!e_q[0] && (e_q != 4'd0))
              tx_q <= {tx_q[6:0], 1'b0};
          end else begin
            if (e_q[0])
              tx_q <= {tx_q[6:0], 1'b0};
          end

          if (e_q == 4'd15) begin
            busy_q <= 1'b0;
            if (bcnt_q == icnt)
              bcnt_q <= 2'd0;
            else
              bcnt_q <= bcnt_q + 2'd1;
          end
        end
      end
    end
  end

endmodule
