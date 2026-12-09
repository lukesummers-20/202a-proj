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
    S_IDLE, S_SA, S_SB, S_SC, S_SD,
    S_B0, S_B1, S_B2, S_B3,
    S_TA, S_TB, S_TC, S_TD, S_HOLD
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic        en_r, ien_r;
  logic [7:0]  tx_r, rx_r, tx_sh;
  logic [3:0]  bitcnt;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack_r, busy_r, al_r, tip_r, if_r;
  logic        scl_pv, sda_pv;

  logic        acc, wcr, cmd_go, iack_wr;
  logic        in_stop, wait_scl, counting, slot_end;
  logic        bus_start, bus_stop, bit_val, intend1;
  logic        al_ev, done_ev;

  always_comb begin
    acc     = cyc_i && stb_i && !ack_o;
    wcr     = acc && we_i && (adr_i == 3'd4);
    iack_wr = wcr && dat_i[0];
    cmd_go  = wcr && en_r && (dat_i[5] || dat_i[4] || dat_i[6]) &&
              (state == S_IDLE || state == S_HOLD);

    in_stop  = (state == S_TA) || (state == S_TB) || (state == S_TC) || (state == S_TD);
    wait_scl = (state == S_SB) || (state == S_B1) || (state == S_TC);
    counting = (state != S_IDLE) && (state != S_HOLD) && !(wait_scl && !scl_i);
    slot_end = counting && (cnt == prer);

    bus_start = scl_i && scl_pv && sda_pv && !sda_i;
    bus_stop  = scl_i && scl_pv && !sda_pv && sda_i;

    bit_val = c_wr ? ((bitcnt == 4'd8) ? 1'b1 : tx_sh[7])
                   : ((bitcnt == 4'd8) ? c_ack : 1'b1);
    intend1 = bit_val && (c_wr ? (bitcnt != 4'd8) : (bitcnt == 4'd8));

    al_ev = (state == S_SB && slot_end && !sda_i) ||
            (state == S_B2 && slot_end && intend1 && !sda_i) ||
            (bus_stop && (state != S_IDLE) && !in_stop);

    done_ev = slot_end && ((state == S_B3 && bitcnt == 4'd8 && !c_sto) || state == S_TD);
  end

  // Bus line outputs: derived from the sequencer state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SA:   begin scl_o = 1'b0; sda_o = 1'b1; end
      S_SB:   begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SC:   begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SD:   begin scl_o = 1'b0; sda_o = 1'b0; end
      S_B0:   begin scl_o = 1'b0; sda_o = bit_val; end
      S_B1:   begin scl_o = 1'b1; sda_o = bit_val; end
      S_B2:   begin scl_o = 1'b1; sda_o = bit_val; end
      S_B3:   begin scl_o = 1'b0; sda_o = bit_val; end
      S_TA:   begin scl_o = 1'b0; sda_o = 1'b1; end
      S_TB:   begin scl_o = 1'b0; sda_o = 1'b0; end
      S_TC:   begin scl_o = 1'b1; sda_o = 1'b0; end
      S_TD:   begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD: begin scl_o = 1'b0; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_comb begin
    inta_o = if_r && ien_r;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      cnt      <= '0;
      en_r     <= 1'b0;
      ien_r    <= 1'b0;
      tx_r     <= '0;
      rx_r     <= '0;
      tx_sh    <= '0;
      bitcnt   <= '0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      rxack_r  <= 1'b0;
      busy_r   <= 1'b0;
      al_r     <= 1'b0;
      tip_r    <= 1'b0;
      if_r     <= 1'b0;
      ack_o    <= 1'b0;
      dat_o    <= '0;
      scl_pv   <= 1'b1;
      sda_pv   <= 1'b1;
    end else begin
      ack_o  <= acc;
      scl_pv <= scl_i;
      sda_pv <= sda_i;

      // register bus access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en_r  <= dat_i[7];
              ien_r <= dat_i[6];
            end
            3'd3: tx_r <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {en_r, ien_r, 6'b0};
            3'd3: dat_o <= rx_r;
            3'd4: dat_o <= {rxack_r, busy_r, al_r, 3'b0, tip_r, if_r};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // bus activity tracking
      if (bus_start)     busy_r <= 1'b1;
      else if (bus_stop) busy_r <= 1'b0;

      // bit-cycle counter
      if (!counting || slot_end) cnt <= '0;
      else                       cnt <= cnt + 16'd1;

      // command start
      if (cmd_go) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        tx_sh  <= tx_r;
        bitcnt <= 4'd0;
        tip_r  <= dat_i[5] | dat_i[4];
        if (dat_i[7]) begin
          al_r  <= 1'b0;
          state <= (state == S_HOLD) ? S_SA : S_SB;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_B0;
        end else begin
          state <= (state == S_HOLD) ? S_TB : S_TA;
        end
      end else if (al_ev) begin
        state <= S_IDLE;
        tip_r <= 1'b0;
        al_r  <= 1'b1;
      end else if (slot_end) begin
        case (state)
          S_SA: state <= S_SB;
          S_SB: state <= S_SC;
          S_SC: state <= S_SD;
          S_SD: state <= (c_wr | c_rd) ? S_B0 : (c_sto ? S_TB : S_HOLD);
          S_B0: state <= S_B1;
          S_B1: state <= S_B2;
          S_B2: state <= S_B3;
          S_B3: begin
            if (bitcnt == 4'd8) begin
              state <= c_sto ? S_TB : S_HOLD;
            end else begin
              bitcnt <= bitcnt + 4'd1;
              tx_sh  <= {tx_sh[6:0], 1'b0};
              state  <= S_B0;
            end
          end
          S_TA: state <= S_TB;
          S_TB: state <= S_TC;
          S_TC: state <= S_TD;
          S_TD: state <= S_IDLE;
          default: ;
        endcase
      end

      // sampling of received / acknowledge bits
      if (slot_end && state == S_B2) begin
        if (c_rd && bitcnt != 4'd8) rx_r <= {rx_r[6:0], sda_i};
        if (c_wr && bitcnt == 4'd8) rxack_r <= sda_i;
      end

      // command completion
      if (done_ev) tip_r <= 1'b0;

      // interrupt flag: IACK clear, then completion / arbitration loss sets
      if (iack_wr) if_r <= 1'b0;
      if (done_ev || al_ev) if_r <= 1'b1;
    end
  end

endmodule
