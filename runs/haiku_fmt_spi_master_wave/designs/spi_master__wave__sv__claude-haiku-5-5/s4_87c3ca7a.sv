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

  // ---------------- configuration / status registers ----------------
  logic [1:0]  spr_q, espr_q;
  logic        cpha_q, cpol_q, rsv0_q, spe_q, spie_q;
  logic [3:0]  rsv1_q;
  logic [1:0]  icnt_q;
  logic        spif_q, wcol_q;

  // ---------------- FIFOs ----------------
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp_q, wrp_q, rwp_q, rrp_q;
  logic [2:0]  wcnt_q, rcnt_q;

  // ---------------- transfer engine ----------------
  logic [7:0]  txs_q, rxs_q;
  logic        busy_q;
  logic [3:0]  e_q;        // sck edge index within byte (0..15)
  logic [11:0] hcnt_q;     // clk cycles within half period
  logic [1:0]  tcnt_q;     // transfers counted towards SPIF

  // ---------------- combinational helpers ----------------
  logic        access, wr_spdr, rd_spdr, tick, byte_done, wstart;
  logic        wpush, wcol_set, rd_pop, rpush;
  logic [7:0]  rx_val;
  logic [11:0] half_m1;

  function automatic logic [11:0] half_cycles(input logic [3:0] code);
    case (code)
      4'd0:    half_cycles = 12'd1;
      4'd1:    half_cycles = 12'd2;
      4'd2:    half_cycles = 12'd4;
      4'd3:    half_cycles = 12'd16;
      4'd4:    half_cycles = 12'd32;
      4'd5:    half_cycles = 12'd8;
      4'd6:    half_cycles = 12'd64;
      4'd7:    half_cycles = 12'd128;
      4'd8:    half_cycles = 12'd256;
      4'd9:    half_cycles = 12'd512;
      4'd10:   half_cycles = 12'd1024;
      4'd11:   half_cycles = 12'd2048;
      default: half_cycles = 12'd1;
    endcase
  endfunction

  always_comb begin
    half_m1   = half_cycles({espr_q, spr_q}) - 12'd1;
    access    = cyc_i & stb_i & ~ack_o;
    wr_spdr   = access & we_i & (adr_i == 2'd2);
    rd_spdr   = access & ~we_i & (adr_i == 2'd2);
    tick      = spe_q & busy_q & (hcnt_q == half_m1);
    byte_done = tick & (e_q == 4'd15);
    wstart    = spe_q & ~busy_q & (wcnt_q != 3'd0);
    wpush     = wr_spdr & spe_q & (wcnt_q != 3'd4);
    wcol_set  = wr_spdr & spe_q & (wcnt_q == 3'd4);
    rd_pop    = rd_spdr & (rcnt_q != 3'd0);
    rpush     = byte_done & (rcnt_q != 3'd4);
    rx_val    = cpha_q ? {rxs_q[6:0], miso_i} : rxs_q;
    inta_o    = spif_q & spie_q;
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spr_q   <= 2'd0;
      espr_q  <= 2'd0;
      cpha_q  <= 1'b0;
      cpol_q  <= 1'b0;
      rsv0_q  <= 1'b0;
      spe_q   <= 1'b0;
      spie_q  <= 1'b0;
      rsv1_q  <= 4'd0;
      icnt_q  <= 2'd0;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      wwp_q   <= 2'd0;
      wrp_q   <= 2'd0;
      rwp_q   <= 2'd0;
      rrp_q   <= 2'd0;
      wcnt_q  <= 3'd0;
      rcnt_q  <= 3'd0;
      txs_q   <= 8'd0;
      rxs_q   <= 8'd0;
      busy_q  <= 1'b0;
      e_q     <= 4'd0;
      hcnt_q  <= 12'd0;
      tcnt_q  <= 2'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
    end else begin
      // ---------- bus interface ----------
      ack_o <= access;

      if (access) begin
        case (adr_i)
          2'd0: dat_o <= {spie_q, spe_q, rsv0_q, 1'b1, cpol_q, cpha_q, spr_q};
          2'd1: dat_o <= {spif_q, wcol_q, 2'b00, (wcnt_q == 3'd4), (wcnt_q == 3'd0),
                          (rcnt_q == 3'd4), (rcnt_q == 3'd0)};
          2'd2: dat_o <= (rcnt_q != 3'd0) ? rmem[rrp_q] : 8'h00;
          2'd3: dat_o <= {icnt_q, rsv1_q, espr_q};
          default: dat_o <= 8'h00;
        endcase
      end

      if (access && we_i) begin
        case (adr_i)
          2'd0: begin
            spr_q  <= dat_i[1:0];
            cpha_q <= dat_i[2];
            cpol_q <= dat_i[3];
            rsv0_q <= dat_i[5];
            spe_q  <= dat_i[6];
            spie_q <= dat_i[7];
          end
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: begin
            espr_q <= dat_i[1:0];
            rsv1_q <= dat_i[5:2];
            icnt_q <= dat_i[7:6];
          end
          default: ;
        endcase
      end

      // ---------- write FIFO ----------
      if (wpush) begin
        wmem[wwp_q] <= dat_i;
        wwp_q       <= wwp_q + 2'd1;
      end
      if (wcol_set) wcol_q <= 1'b1;

      case ({wpush, wstart})
        2'b10: wcnt_q <= wcnt_q + 3'd1;
        2'b01: wcnt_q <= wcnt_q - 3'd1;
        default: ;
      endcase

      // ---------- read FIFO ----------
      if (rpush) begin
        rmem[rwp_q] <= rx_val;
        rwp_q       <= rwp_q + 2'd1;
      end
      if (rd_pop) rrp_q <= rrp_q + 2'd1;

      case ({rpush, rd_pop})
        2'b10: rcnt_q <= rcnt_q + 3'd1;
        2'b01: rcnt_q <= rcnt_q - 3'd1;
        default: ;
      endcase

      // ---------- transfer engine ----------
      if (spe_q) begin
        if (busy_q) begin
          if (tick) begin
            hcnt_q <= 12'd0;
            sck_o  <= ~sck_o;
            e_q    <= e_q + 4'd1;

            // sample miso: CPHA=0 on leading (even) edges, CPHA=1 on trailing (odd)
            if (e_q[0] == cpha_q) rxs_q <= {rxs_q[6:0], miso_i};

            // drive mosi
            if (cpha_q == 1'b0) begin
              if (e_q[0]) begin
                txs_q  <= txs_q << 1;
                mosi_o <= txs_q[6];
              end
            end else begin
              if (!e_q[0]) begin
                txs_q  <= txs_q << 1;
                mosi_o <= txs_q[7];
              end
            end

            // end of byte
            if (byte_done) begin
              busy_q <= 1'b0;
              if (tcnt_q == icnt_q) begin
                tcnt_q <= 2'd0;
                spif_q <= 1'b1;
              end else begin
                tcnt_q <= tcnt_q + 2'd1;
              end
            end
          end else begin
            hcnt_q <= hcnt_q + 12'd1;
          end
        end else begin
          sck_o <= cpol_q;
          if (wstart) begin
            busy_q <= 1'b1;
            e_q    <= 4'd0;
            hcnt_q <= 12'd0;
            txs_q  <= wmem[wrp_q];
            mosi_o <= wmem[wrp_q][7];
            wrp_q  <= wrp_q + 2'd1;
          end
        end
      end else begin
        // core disabled: clear everything
        busy_q <= 1'b0;
        sck_o  <= 1'b0;
        e_q    <= 4'd0;
        hcnt_q <= 12'd0;
        tcnt_q <= 2'd0;
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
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
