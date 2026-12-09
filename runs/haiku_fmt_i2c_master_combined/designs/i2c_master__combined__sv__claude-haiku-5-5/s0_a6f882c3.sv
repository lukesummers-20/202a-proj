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
    S_TA, S_TB, S_TC
  } state_t;

  state_t state;

  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        sta_c, sto_c, rd_c, wr_c, ack_c;
  logic        tip, al, busy, rxack, ifl, held, cmd_act;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        scl_q, sda_q;

  logic req;
  logic bit_sda;
  logic cnt_en, step_done, in_stop, arb_chk, arb_lost;
  logic start_det, stop_det, finish;

  assign req = cyc_i & stb_i & ~ack_o;

  // ---------------- combinational control ----------------
  always_comb begin
    bit_sda = (bcnt == 4'd8) ? (rd_c ? ack_c : 1'b1) : (wr_c ? sh[7] : 1'b1);

    case (state)
      S_IDLE: begin scl_o = ~held; sda_o = 1'b1; end
      S_SA:   begin scl_o = 1'b0;  sda_o = 1'b1; end
      S_SB:   begin scl_o = 1'b1;  sda_o = 1'b1; end
      S_SC:   begin scl_o = 1'b1;  sda_o = 1'b0; end
      S_SD:   begin scl_o = 1'b0;  sda_o = 1'b0; end
      S_B0,
      S_B1:   begin scl_o = 1'b0;  sda_o = bit_sda; end
      S_B2,
      S_B3:   begin scl_o = 1'b1;  sda_o = bit_sda; end
      S_TA:   begin scl_o = 1'b0;  sda_o = 1'b0; end
      S_TB:   begin scl_o = 1'b1;  sda_o = 1'b0; end
      S_TC:   begin scl_o = 1'b1;  sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase

    inta_o = ifl & ien;

    // counting: low phases always count, high phases count only when the bus clock is high
    cnt_en    = (state != S_IDLE) && ((scl_o == 1'b0) || scl_i);
    step_done = cnt_en && (cnt == prer);
    in_stop   = (state == S_TA) || (state == S_TB) || (state == S_TC);

    arb_chk = ((state == S_B2) || (state == S_B3)) &&
              (((wr_c && (bcnt != 4'd8) && sh[7])) || (rd_c && (bcnt == 4'd8) && ack_c));

    start_det = scl_i && scl_q && !sda_i && sda_q;
    stop_det  = scl_i && scl_q && sda_i && !sda_q;

    arb_lost = cmd_act &&
               ((arb_chk && !sda_i && scl_i) || (stop_det && !in_stop));

    finish = step_done &&
             (((state == S_SD) && !(wr_c || rd_c) && !sto_c) ||
              ((state == S_B3) && (bcnt == 4'd8) && !sto_c) ||
              (state == S_TC));
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      sh      <= 8'h00;
      sta_c   <= 1'b0;
      sto_c   <= 1'b0;
      rd_c    <= 1'b0;
      wr_c    <= 1'b0;
      ack_c   <= 1'b0;
      tip     <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      ifl     <= 1'b0;
      held    <= 1'b0;
      cmd_act <= 1'b0;
      bcnt    <= 4'd0;
      cnt     <= 16'd0;
      scl_q   <= 1'b1;
      sda_q   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
      ack_o <= cyc_i & stb_i & ~ack_o;

      // bus-level busy tracking
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // register access (executed once per access)
      if (req) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b0};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, ifl};
          default: dat_o <= 8'h00;
        endcase

        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0])
                ifl <= 1'b0;
              if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                sta_c   <= dat_i[7];
                sto_c   <= dat_i[6];
                rd_c    <= dat_i[5];
                wr_c    <= dat_i[4];
                ack_c   <= dat_i[3];
                cmd_act <= 1'b1;
                tip     <= 1'b1;
                sh      <= txr;
                bcnt    <= 4'd0;
                cnt     <= 16'd0;
                if (dat_i[7])
                  al <= 1'b0;
                if (dat_i[7])
                  state <= held ? S_SA : S_SB;
                else if (dat_i[5] || dat_i[4])
                  state <= S_B0;
                else
                  state <= S_TA;
              end
            end
            default: ;
          endcase
        end
      end

      // capture received byte / acknowledge at the end of the ninth-bit high phase
      if (step_done && (state == S_B3) && (bcnt == 4'd8)) begin
        if (rd_c) rxr   <= sh;
        if (wr_c) rxack <= sda_i;
      end

      // command sequencer
      if (arb_lost) begin
        state   <= S_IDLE;
        held    <= 1'b0;
        cmd_act <= 1'b0;
        tip     <= 1'b0;
        al      <= 1'b1;
        ifl     <= 1'b1;
        cnt     <= 16'd0;
      end else if (state != S_IDLE) begin
        if (step_done) begin
          cnt <= 16'd0;
          case (state)
            S_SA: state <= S_SB;
            S_SB: state <= S_SC;
            S_SC: begin
              state <= S_SD;
              held  <= 1'b1;
            end
            S_SD: begin
              if (wr_c || rd_c) state <= S_B0;
              else if (sto_c)   state <= S_TA;
              else              state <= S_IDLE;
            end
            S_B0: state <= S_B1;
            S_B1: state <= S_B2;
            S_B2: state <= S_B3;
            S_B3: begin
              if (bcnt == 4'd8) begin
                bcnt <= 4'd0;
                if (sto_c) state <= S_TA;
                else       state <= S_IDLE;
              end else begin
                bcnt  <= bcnt + 4'd1;
                sh    <= {sh[6:0], sda_i};
                state <= S_B0;
              end
            end
            S_TA: state <= S_TB;
            S_TB: state <= S_TC;
            S_TC: begin
              state <= S_IDLE;
              held  <= 1'b0;
            end
            default: state <= S_IDLE;
          endcase

          if (finish) begin
            cmd_act <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b1;
          end
        end else if (cnt_en) begin
          cnt <= cnt + 16'd1;
        end
      end
    end
  end

endmodule
