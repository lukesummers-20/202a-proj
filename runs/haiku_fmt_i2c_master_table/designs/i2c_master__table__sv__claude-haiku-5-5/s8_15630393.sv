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
    S_IDLE = 4'd0,
    S_HOLD = 4'd1,
    S_RS0  = 4'd2,
    S_STA1 = 4'd3,
    S_STA2 = 4'd4,
    S_STA3 = 4'd5,
    S_BQ0  = 4'd6,
    S_BQ1  = 4'd7,
    S_BQ2  = 4'd8,
    S_BQ3  = 4'd9,
    S_STO1 = 4'd10,
    S_STO2 = 4'd11,
    S_STO3 = 4'd12
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en_q, ien_q;
  logic [7:0]  txr, rxr, sh;
  logic        rxack_q, busy_q, al_q, tip_q, if_q;
  logic [15:0] cnt;
  logic [3:0]  bitcnt;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        prev_scl, prev_sda;
  logic [7:0]  rd_val;
  logic        acc, cmd_acc, iack_acc;
  logic        bit_sda, high_st, active, adv;
  logic        start_seen, stop_seen, al_data, al_stop, al_evt;

  // ---------------- bus access decode ----------------
  assign acc = cyc_i & stb_i & ~ack_o;

  assign active = (state != S_IDLE) && (state != S_HOLD);

  assign cmd_acc  = acc & we_i & (adr_i == 3'd4) & en_q & ~active &
                    (dat_i[6] | dat_i[5] | dat_i[4]);
  assign iack_acc = acc & we_i & (adr_i == 3'd4) & dat_i[0];

  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {en_q, ien_q, 6'b0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack_q, busy_q, al_q, 3'b0, tip_q, if_q};
      default: rd_val = 8'h00;
    endcase
  end

  // ---------------- bit-level helpers ----------------
  assign bit_sda = (bitcnt == 4'd8) ? (c_rd ? c_ack : 1'b1)
                                    : (c_rd ? 1'b1 : sh[7]);

  assign high_st = (state == S_STA1) || (state == S_STA2) ||
                   (state == S_BQ1)  || (state == S_BQ2) ||
                   (state == S_STO2) || (state == S_STO3);

  // end of current primitive (high phases wait for the bus clock to be high)
  assign adv = (cnt == prer) && (!high_st || scl_i);

  // ---------------- bus monitor ----------------
  assign start_seen = scl_i & prev_scl & prev_sda & ~sda_i;
  assign stop_seen  = scl_i & prev_scl & ~prev_sda & sda_i;

  // arbitration lost: released data 1 while bus data is 0 (checkable bits only)
  assign al_data = (state == S_BQ2) && scl_i && bit_sda && ~sda_i &&
                   (c_rd ? (bitcnt == 4'd8) : (bitcnt != 4'd8));

  // foreign STOP during a command that is not generating a STOP
  assign al_stop = active && stop_seen &&
                   (state != S_STO1) && (state != S_STO2) && (state != S_STO3);

  assign al_evt = al_data | al_stop;

  // ---------------- interrupt ----------------
  assign inta_o = if_q & ien_q;

  // ---------------- line drive (Moore, from state) ----------------
  always_comb begin
    case (state)
      S_IDLE:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_RS0:   begin scl_o = 1'b0; sda_o = 1'b1; end
      S_STA1:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_STA2:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STA3:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_BQ0:   begin scl_o = 1'b0; sda_o = bit_sda; end
      S_BQ1:   begin scl_o = 1'b1; sda_o = bit_sda; end
      S_BQ2:   begin scl_o = 1'b1; sda_o = bit_sda; end
      S_BQ3:   begin scl_o = 1'b0; sda_o = bit_sda; end
      S_STO1:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO2:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO3:  begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      en_q     <= 1'b0;
      ien_q    <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      rxack_q  <= 1'b0;
      busy_q   <= 1'b0;
      al_q     <= 1'b0;
      tip_q    <= 1'b0;
      if_q     <= 1'b0;
      cnt      <= 16'd0;
      bitcnt   <= 4'd0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      // bus register writes
      if (acc && we_i) begin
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

      // bus register reads
      if (acc && !we_i) dat_o <= rd_val;

      // interrupt flag clear
      if (iack_acc) if_q <= 1'b0;

      // bus busy tracking
      if (start_seen)     busy_q <= 1'b1;
      else if (stop_seen) busy_q <= 1'b0;

      // command engine
      if (cmd_acc) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        sh     <= txr;
        bitcnt <= 4'd0;
        cnt    <= 16'd0;
        if (dat_i[7]) begin
          al_q  <= 1'b0;
          state <= (state == S_HOLD) ? S_RS0 : S_STA1;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_BQ0;
        end else begin
          state <= S_STO1;
        end
        if (dat_i[5] | dat_i[4]) tip_q <= 1'b1;
      end else if (al_evt) begin
        state <= S_IDLE;
        cnt   <= 16'd0;
        al_q  <= 1'b1;
        tip_q <= 1'b0;
        if_q  <= 1'b1;
      end else if (!active) begin
        cnt <= 16'd0;
      end else begin
        if (adv) cnt <= 16'd0;
        else if (!high_st || scl_i) cnt <= cnt + 16'd1;

        case (state)
          S_RS0: if (adv) state <= S_STA1;
          S_STA1: if (adv) state <= S_STA2;
          S_STA2: if (adv) state <= S_STA3;
          S_STA3: if (adv) begin
            if (c_rd || c_wr) begin
              state <= S_BQ0;
            end else if (c_sto) begin
              state <= S_STO1;
            end else begin
              state <= S_HOLD;
              if_q  <= 1'b1;
              tip_q <= 1'b0;
            end
          end
          S_BQ0: if (adv) state <= S_BQ1;
          S_BQ1: if (adv) state <= S_BQ2;
          S_BQ2: if (adv) begin
            state <= S_BQ3;
            if (c_rd && (bitcnt != 4'd8)) sh <= {sh[6:0], sda_i};
            if (!c_rd && (bitcnt == 4'd8)) rxack_q <= sda_i;
          end
          S_BQ3: if (adv) begin
            if (bitcnt == 4'd8) begin
              if (c_rd) rxr <= sh;
              if (c_sto) begin
                state <= S_STO1;
              end else begin
                state <= S_HOLD;
                if_q  <= 1'b1;
                tip_q <= 1'b0;
              end
            end else begin
              bitcnt <= bitcnt + 4'd1;
              if (!c_rd) sh <= {sh[6:0], 1'b0};
              state  <= S_BQ0;
            end
          end
          S_STO1: if (adv) state <= S_STO2;
          S_STO2: if (adv) state <= S_STO3;
          S_STO3: if (adv) begin
            state <= S_IDLE;
            if_q  <= 1'b1;
            tip_q <= 1'b0;
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
