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
    S_IDLE, S_HOLD,
    S_ST0, S_ST1, S_ST2, S_ST3,
    S_WLO, S_WHI,
    S_RLO, S_RHI,
    S_ALO, S_AHI,
    S_ELO,
    S_SP0, S_SP1, S_SP2
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en_q, ien_q;
  logic [7:0]  txr, rxr, rxsr;
  logic        rxack_q, busy_q, al_q, tip_q, if_q;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitcnt;
  logic        sda_prev;

  logic        access, accept, busy_st, hi_st, cnt_en, last, adv; logic [16:0] pcnt;
  logic        start_det, stop_det, wbit;
  logic        al_w, al_a, al_s, al_evt;
  logic [7:0]  rd_mux;
  logic [7:0]  sr_val;

  assign access   = cyc_i & stb_i & ~ack_o;
  assign accept   = access & we_i & (adr_i == 3'd4) & en_q &
                    (dat_i[6] | dat_i[5] | dat_i[4]) &
                    ((state == S_IDLE) || (state == S_HOLD));
  assign busy_st  = (state != S_IDLE) && (state != S_HOLD);
  assign hi_st    = (state == S_ST1) || (state == S_ST2) || (state == S_WHI) ||
                    (state == S_RHI) || (state == S_AHI) ||
                    (state == S_SP1) || (state == S_SP2);
  assign cnt_en   = !hi_st || scl_i;
  assign last     = (pcnt == {prer,1'b1});
  assign adv      = busy_st && cnt_en && last;

  assign start_det = scl_i & sda_prev & ~sda_i;
  assign stop_det  = scl_i & ~sda_prev & sda_i;

  assign wbit = bitcnt[3] ? 1'b1 : txr[3'd7 - bitcnt[2:0]];

  assign al_w   = (state == S_WHI) & ~bitcnt[3] & scl_i & sda_o & ~sda_i;
  assign al_a   = (state == S_AHI) & scl_i & sda_o & ~sda_i;
  assign al_s   = busy_st & stop_det &
                  ~((state == S_SP0) | (state == S_SP1) | (state == S_SP2));
  assign al_evt = al_w | al_a | al_s;

  assign sr_val  = {rxack_q, busy_q, al_q, 3'b000, tip_q, if_q};
  assign inta_o  = if_q & ien_q;

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en_q, ien_q, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = sr_val;
      default: rd_mux = 8'h00;
    endcase
  end

  // Output decode (line levels per state)
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_ST0:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_ST1:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_ST2:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_ST3:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_WLO:  begin scl_o = 1'b0; sda_o = wbit; end
      S_WHI:  begin scl_o = 1'b1; sda_o = wbit; end
      S_RLO:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_RHI:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_ALO:  begin scl_o = 1'b0; sda_o = c_ack; end
      S_AHI:  begin scl_o = 1'b1; sda_o = c_ack; end
      S_ELO:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_SP0:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_SP1:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SP2:  begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  // Phase timing counter
  always_ff @(posedge clk) begin
    if (rst) begin
      pcnt <= '0;
    end else begin
      if (!busy_st || adv)
        pcnt <= '0;
      else if (cnt_en)
        pcnt <= pcnt + 17'd1;
    end
  end

  // Registers, bus interface, and bit-level state machine
  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      en_q     <= 1'b0;
      ien_q    <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rxsr     <= 8'h00;
      rxack_q  <= 1'b0;
      busy_q   <= 1'b0;
      al_q     <= 1'b0;
      tip_q    <= 1'b0;
      if_q     <= 1'b0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      bitcnt   <= 4'd0;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      sda_prev <= sda_i;
      ack_o    <= access;
      if (access) dat_o <= rd_mux;

      // Register writes
      if (access && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en_q  <= dat_i[7];
            ien_q <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          default: ;
        endcase
      end

      // IACK clear (completions below override)
      if (access && we_i && (adr_i == 3'd4) && dat_i[0])
        if_q <= 1'b0;

      // Bus busy tracking
      if (start_det)      busy_q <= 1'b1;
      else if (stop_det)  busy_q <= 1'b0;

      if (accept) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        tip_q  <= 1'b1;
        bitcnt <= 4'd0;
        if (dat_i[7]) al_q <= 1'b0;
        if (dat_i[7])
          state <= (state == S_HOLD) ? S_ST0 : S_ST1;
        else if (dat_i[4])
          state <= S_WLO;
        else if (dat_i[5])
          state <= S_RLO;
        else
          state <= S_SP0;
      end else if (al_evt) begin
        state  <= S_IDLE;
        al_q   <= 1'b1;
        tip_q  <= 1'b0;
        if_q   <= 1'b1;
        bitcnt <= 4'd0;
      end else if (adv) begin
        case (state)
          S_ST0: state <= S_ST1;
          S_ST1: state <= S_ST2;
          S_ST2: state <= S_ST3;
          S_ST3: begin
            if (c_wr)       state <= S_WLO;
            else if (c_rd)  state <= S_RLO;
            else if (c_sto) state <= S_SP0;
            else begin
              state <= S_HOLD;
              tip_q <= 1'b0;
              if_q  <= 1'b1;
            end
          end
          S_WLO: state <= S_WHI;
          S_WHI: begin
            rxack_q <= sda_i;
            if (bitcnt[3]) begin
              state  <= S_ELO;
              bitcnt <= 4'd0;
            end else begin
              state  <= S_WLO;
              bitcnt <= bitcnt + 4'd1;
            end
          end
          S_RLO: state <= S_RHI;
          S_RHI: begin
            rxsr <= {rxsr[6:0], sda_i};
            if (bitcnt == 4'd7) begin
              state  <= S_ALO;
              bitcnt <= 4'd0;
            end else begin
              state  <= S_RLO;
              bitcnt <= bitcnt + 4'd1;
            end
          end
          S_ALO: state <= S_AHI;
          S_AHI: begin
            rxr   <= rxsr;
            state <= S_ELO;
          end
          S_ELO: begin
            if (c_sto) state <= S_SP0;
            else begin
              state <= S_HOLD;
              tip_q <= 1'b0;
              if_q  <= 1'b1;
            end
          end
          S_SP0: state <= S_SP1;
          S_SP1: state <= S_SP2;
          S_SP2: begin
            state <= S_IDLE;
            tip_q <= 1'b0;
            if_q  <= 1'b1;
          end
          default: ;
        endcase
      end
    end
  end

endmodule
