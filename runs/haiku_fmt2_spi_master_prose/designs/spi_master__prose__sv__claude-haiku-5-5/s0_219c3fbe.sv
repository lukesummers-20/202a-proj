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
  // Helper: half-period minus one (in clk cycles) from 4-bit rate code
  // ------------------------------------------------------------------
  function automatic logic [11:0] half_minus1(input logic [3:0] code);
    case (code)
      4'b0000: half_minus1 = 12'd0;     // period 2    -> half 1
      4'b0001: half_minus1 = 12'd1;     // period 4    -> half 2
      4'b0010: half_minus1 = 12'd3;     // period 8    -> half 4
      4'b0011: half_minus1 = 12'd15;    // period 32   -> half 16
      4'b0100: half_minus1 = 12'd31;    // period 64   -> half 32
      4'b0101: half_minus1 = 12'd7;     // period 16   -> half 8
      4'b0110: half_minus1 = 12'd63;    // period 128  -> half 64
      4'b0111: half_minus1 = 12'd127;   // period 256  -> half 128
      4'b1000: half_minus1 = 12'd255;   // period 512  -> half 256
      4'b1001: half_minus1 = 12'd511;   // period 1024 -> half 512
      4'b1010: half_minus1 = 12'd1023;  // period 2048 -> half 1024
      4'b1011: half_minus1 = 12'd2047;  // period 4096 -> half 2048
      default: half_minus1 = 12'd0;
    endcase
  endfunction

  // ------------------------------------------------------------------
  // Registers
  // ------------------------------------------------------------------
  logic [7:0] spcr;
  logic [7:0] sper;
  logic       spif;
  logic       wcol;
  logic       ack_q;

  logic spie, spe, cpol, cpha;
  logic [1:0] spr, espr;
  logic [1:0] icnt;
  assign spie = spcr[7];
  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign spr  = spcr[1:0];
  assign espr = sper[1:0];
  assign icnt = sper[7:6];

  // ------------------------------------------------------------------
  // Bus access
  // ------------------------------------------------------------------
  logic acc;
  assign acc = cyc_i & stb_i & ~ack_q;
  assign ack_o = ack_q;

  logic acc_wr_dr, acc_rd_dr;
  assign acc_wr_dr = acc & we_i  & (adr_i == 2'd2) & spe;
  assign acc_rd_dr = acc & ~we_i & (adr_i == 2'd2);

  logic [7:0] rd_mux;
  always_comb begin
    case (adr_i)
      2'd0:    rd_mux = spcr;
      2'd1:    rd_mux = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_mux = rf_mem[rf_rp];
      default: rd_mux = sper;
    endcase
  end

  // ------------------------------------------------------------------
  // Transfer engine state
  // ------------------------------------------------------------------
  logic        busy;
  logic [11:0] hcnt;
  logic [3:0]  kidx;
  logic [7:0]  tx_sh;
  logic [7:0]  rx_sh;
  logic [1:0]  bcnt;
  logic [11:0] hm1;
  logic [7:0]  rx_byte;

  assign hm1     = half_minus1({espr, spr});
  assign rx_byte = {rx_sh[6:0], miso_i};

  // ------------------------------------------------------------------
  // FIFOs
  // ------------------------------------------------------------------
  logic [7:0] wf_mem [0:3];
  logic [7:0] rf_mem [0:3];
  logic [1:0] wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0] wf_cnt, rf_cnt;
  logic       wf_empty, wf_full, rf_empty, rf_full;

  assign wf_empty = (wf_cnt == 3'd0);
  assign wf_full  = (wf_cnt == 3'd4);
  assign rf_empty = (rf_cnt == 3'd0);
  assign rf_full  = (rf_cnt == 3'd4);

  logic wf_push, rf_push, rf_pop, start, xfer_done;
  assign wf_push   = acc_wr_dr & ~wf_full;
  assign start     = spe & ~busy & ~wf_empty;
  assign xfer_done = spe & busy & (hcnt == hm1) & (kidx == 4'd15);
  assign rf_push   = xfer_done & ~rf_full;
  assign rf_pop    = acc_rd_dr & ~rf_empty;

  assign inta_o = spif & spie;

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      ack_q   <= 1'b0;
      dat_o   <= 8'h00;
      sck_o   <= 1'b0;
      mosi_o  <= 1'b0;
      busy    <= 1'b0;
      hcnt    <= 12'd0;
      kidx    <= 4'd0;
      tx_sh   <= 8'h00;
      rx_sh   <= 8'h00;
      bcnt    <= 2'd0;
      wf_wp   <= 2'd0;
      wf_rp   <= 2'd0;
      rf_wp   <= 2'd0;
      rf_rp   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_cnt  <= 3'd0;
    end else begin
      ack_q <= acc;

      // ---- bus register access ----
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            2'd1: begin
              if (dat_i[7]) spif <= 1'b0;
              if (dat_i[6]) wcol <= 1'b0;
            end
            2'd2: begin
              if (spe && wf_full) wcol <= 1'b1;
            end
            2'd3: sper <= dat_i;
            default: ;
          endcase
        end else begin
          dat_o <= rd_mux;
        end
      end

      if (!spe) begin
        // ---- core disabled ----
        busy   <= 1'b0;
        sck_o  <= 1'b0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        bcnt   <= 2'd0;
        wf_cnt <= 3'd0;
        wf_wp  <= 2'd0;
        wf_rp  <= 2'd0;
        rf_cnt <= 3'd0;
        rf_wp  <= 2'd0;
        rf_rp  <= 2'd0;
      end else begin
        // ---- write FIFO ----
        if (wf_push) begin
          wf_mem[wf_wp] <= dat_i;
          wf_wp <= wf_wp + 2'd1;
        end
        if (start) wf_rp <= wf_rp + 2'd1;
        wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, start};

        // ---- read FIFO ----
        if (rf_push) begin
          rf_mem[rf_wp] <= rx_byte;
          rf_wp <= rf_wp + 2'd1;
        end
        if (rf_pop) rf_rp <= rf_rp + 2'd1;
        rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

        // ---- transfer engine ----
        if (!busy) begin
          sck_o <= cpol;
          if (start) begin
            busy   <= 1'b1;
            tx_sh  <= wf_mem[wf_rp];
            mosi_o <= wf_mem[wf_rp][7];
            hcnt   <= 12'd0;
            kidx   <= 4'd0;
          end
        end else begin
          if (hcnt == hm1) begin
            hcnt  <= 12'd0;
            sck_o <= ~sck_o;
            kidx  <= kidx + 4'd1;
            if (!kidx[0]) begin
              // leading edge
              if (cpha) begin
                mosi_o <= tx_sh[7];
                tx_sh  <= tx_sh << 1;
              end
            end else begin
              // trailing edge: sample MISO
              rx_sh <= {rx_sh[6:0], miso_i};
              if (!cpha) begin
                mosi_o <= tx_sh[6];
                tx_sh  <= tx_sh << 1;
              end
            end
            if (kidx == 4'd15) begin
              busy <= 1'b0;
              if (bcnt == icnt) begin
                bcnt <= 2'd0;
                spif <= 1'b1;      // set takes priority over clear
              end else begin
                bcnt <= bcnt + 2'd1;
              end
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end
      end
    end
  end

endmodule
