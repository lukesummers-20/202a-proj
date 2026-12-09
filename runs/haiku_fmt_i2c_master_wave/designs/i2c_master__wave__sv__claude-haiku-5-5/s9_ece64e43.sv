module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [3:0] {
    S_IDLE, S_HOLD, S_RSTA, S_SHI, S_SSDA, S_SLO,
    S_BLO0, S_BLO1, S_BHI0, S_BHI1, S_FIN, S_OLO, S_OHI, S_OREL
  } state_t;

  state_t state;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, shreg, rd_mux;
  logic [3:0]  bitcnt;
  logic        if_q, tip_q, al_q, busy_q, rxack_q;
  logic        c_rd, c_wr, c_sto, c_ack;
  logic        sda_d;
  logic        ack_slot, bit_sda, bit_al;
  logic        acc, cr_wr, cmd_go, cr_iack;
  logic        timed, st_hi, stop_chk, cnt_done;
  logic        start_det, stop_det, abort_now;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign cr_wr     = acc & we_i & (adr_i == 3'd4);
  assign cmd_go    = cr_wr & ctr_en & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign cr_iack   = cr_wr & dat_i[0];
  assign ack_slot  = (bitcnt == 4'd8);
  assign bit_sda   = ack_slot ? (c_rd ? c_ack : 1'b1) : (c_rd ? 1'b1 : shreg[7]);
  assign timed     = ~((state == S_IDLE) | (state == S_HOLD));
  assign st_hi     = (state == S_SHI) | (state == S_SSDA) | (state == S_BHI0) |
                     (state == S_BHI1) | (state == S_OHI) | (state == S_OREL);
  assign stop_chk  = timed & ~((state == S_OLO) | (state == S_OHI) | (state == S_OREL));
  assign cnt_done  = timed & (~st_hi | scl_i) & (cnt == prer);
  assign start_det = scl_i & sda_d & ~sda_i;
  assign stop_det  = scl_i & ~sda_d & sda_i;
  assign bit_al    = (state == S_BHI1) & cnt_done &
                     ((~ack_slot & c_wr & shreg[7] & ~sda_i) |
                      (ack_slot & c_rd & c_ack & ~sda_i));
  assign abort_now = (stop_det & stop_chk) | bit_al;

  // bit timing counter
  always_ff @(posedge clk) begin
    if (rst)                     cnt <= 16'd0;
    else if (!timed)             cnt <= 16'd0;
    else if (st_hi && !scl_i)    cnt <= 16'd0;
    else if (cnt == prer)        cnt <= 16'd0;
    else                         cnt <= cnt + 16'd1;
  end

  // open-drain line outputs derived from state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE, S_SHI, S_OREL: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD, S_RSTA:        begin scl_o = 1'b0; sda_o = 1'b1; end
      S_SSDA, S_OHI:         begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SLO, S_OLO:          begin scl_o = 1'b0; sda_o = 1'b0; end
      S_BLO0, S_BLO1, S_FIN: begin scl_o = 1'b0; sda_o = bit_sda; end
      S_BHI0, S_BHI1:        begin scl_o = 1'b1; sda_o = bit_sda; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  // read mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack_q, busy_q, al_q, 3'b0, tip_q, if_q};
      default: rd_mux = 8'h00;
    endcase
  end

  assign inta_o = if_q & ctr_ien;

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      if_q     <= 1'b0;
      tip_q    <= 1'b0;
      al_q     <= 1'b0;
      busy_q   <= 1'b0;
      rxack_q  <= 1'b0;
      bitcnt   <= 4'd0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_sto    <= 1'b0;
      c_ack    <= 1'b0;
      sda_d    <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      sda_d <= sda_i;
      ack_o <= acc;

      // bus register access
      if (acc) begin
        dat_o <= rd_mux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              ctr_en  <= dat_i[7];
              ctr_ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            default: ;
          endcase
        end
      end

      // interrupt flag clear via IACK
      if (cr_iack) if_q <= 1'b0;

      // bus busy tracking
      if (stop_det)       busy_q <= 1'b0;
      else if (start_det) busy_q <= 1'b1;

      if (abort_now) begin
        state <= S_IDLE;
        al_q  <= 1'b1;
        if_q  <= 1'b1;
        tip_q <= 1'b0;
      end else begin
        case (state)
          S_IDLE, S_HOLD: begin
            if (cmd_go) begin
              tip_q  <= 1'b1;
              c_rd   <= dat_i[5];
              c_wr   <= dat_i[4];
              c_sto  <= dat_i[6];
              c_ack  <= dat_i[3];
              bitcnt <= 4'd0;
              shreg  <= txr;
              if (dat_i[7]) begin
                al_q  <= 1'b0;
                state <= (state == S_HOLD) ? S_RSTA : S_SHI;
              end else if (dat_i[5] | dat_i[4]) begin
                state <= S_BLO0;
              end else begin
                state <= S_OLO;
              end
            end
          end

          S_RSTA: if (cnt_done) state <= S_SHI;
          S_SHI:  if (cnt_done) state <= S_SSDA;
          S_SSDA: if (cnt_done) state <= S_SLO;

          S_SLO: begin
            if (cnt_done) begin
              if (c_wr | c_rd) state <= S_BLO0;
              else if (c_sto)  state <= S_OLO;
              else begin
                if_q  <= 1'b1;
                tip_q <= 1'b0;
                state <= S_HOLD;
              end
            end
          end

          S_BLO0: if (cnt_done) state <= S_BLO1;
          S_BLO1: if (cnt_done) state <= S_BHI0;
          S_BHI0: if (cnt_done) state <= S_BHI1;

          S_BHI1: begin
            if (cnt_done) begin
              if (!ack_slot) begin
                if (c_wr) shreg <= {shreg[6:0], 1'b0};
                else      shreg <= {shreg[6:0], sda_i};
                bitcnt <= bitcnt + 4'd1;
                state  <= S_BLO0;
              end else begin
                if (c_wr) rxack_q <= sda_i;
                else      rxr     <= shreg;
                state <= c_sto ? S_OLO : S_FIN;
              end
            end
          end

          S_FIN: begin
            if (cnt_done) begin
              if_q  <= 1'b1;
              tip_q <= 1'b0;
              state <= S_HOLD;
            end
          end

          S_OLO: if (cnt_done) state <= S_OHI;
          S_OHI: if (cnt_done) state <= S_OREL;

          S_OREL: begin
            if (cnt_done) begin
              if_q   <= 1'b1;
              tip_q  <= 1'b0;
              busy_q <= 1'b0;
              state  <= S_IDLE;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
