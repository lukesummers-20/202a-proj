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
    S_IDLE,
    S_STA_A, S_STA_B, S_STA_C, S_STA_D,
    S_BIT_Q0, S_BIT_Q1, S_BIT_Q2, S_BIT_Q3,
    S_STO_A, S_STO_B, S_STO_C
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, shreg;
  logic        rxack, busy, al, tip, if_;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        scl_q, sda_q;
  logic        wait_st, adv, stop_seen, armed, lost, sto_st;

  always_comb begin
    wait_st   = (state == S_STA_B) || (state == S_BIT_Q1) || (state == S_STO_B);
    adv       = wait_st ? (scl_i && (cnt == 16'd0)) : (cnt == 16'd0);
    stop_seen = scl_i && scl_q && !sda_q && sda_i;
    sto_st    = (state == S_STO_A) || (state == S_STO_B) || (state == S_STO_C);
    armed     = (c_wr && (bcnt != 4'd8)) || (c_rd && (bcnt == 4'd8));
    lost      = (state != S_IDLE) &&
                (((state == S_BIT_Q2) && sda_o && !sda_i && armed) ||
                 (stop_seen && !sto_st));
    inta_o    = if_ && ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= S_IDLE;
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      shreg  <= 8'h00;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      if_    <= 1'b0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      bcnt   <= 4'd0;
      cnt    <= 16'd0;
      scl_q  <= 1'b1;
      sda_q  <= 1'b1;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      ack_o <= 1'b0;
      scl_q <= scl_i;
      sda_q <= sda_i;

      // BUSY follows START / STOP seen on the bus
      if (scl_i && scl_q && sda_q && !sda_i)
        busy <= 1'b1;
      else if (stop_seen)
        busy <= 1'b0;

      // Register bus access (takes effect exactly once)
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en, ien, 6'b0};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, if_};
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
              if (dat_i[0]) if_ <= 1'b0;
              if (en && (state == S_IDLE) && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[5] || dat_i[4]) tip <= 1'b1;
                shreg <= txr;
                bcnt  <= 4'd0;
                cnt   <= prer;
                if (dat_i[7]) begin
                  state <= S_STA_A;
                end else if (dat_i[5] || dat_i[4]) begin
                  state <= S_BIT_Q0;
                  scl_o <= 1'b0;
                  sda_o <= dat_i[4] ? txr[7] : 1'b1;
                end else begin
                  state <= S_STO_A;
                  scl_o <= 1'b0;
                  sda_o <= 1'b0;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // Command sequencer
      if (state != S_IDLE) begin
        if (lost) begin
          state <= S_IDLE;
          scl_o <= 1'b1;
          sda_o <= 1'b1;
          al    <= 1'b1;
          if_   <= 1'b1;
          tip   <= 1'b0;
        end else begin
          if (adv)
            cnt <= prer;
          else if (!wait_st || scl_i)
            cnt <= cnt - 16'd1;

          case (state)
            S_STA_A: begin
              sda_o <= 1'b1;
              if (adv) begin
                state <= S_STA_B;
                scl_o <= 1'b1;
              end
            end

            S_STA_B: begin
              if (adv) begin
                state <= S_STA_C;
                sda_o <= 1'b0;
              end
            end

            S_STA_C: begin
              if (adv) begin
                state <= S_STA_D;
                scl_o <= 1'b0;
              end
            end

            S_STA_D: begin
              if (adv) begin
                if (c_wr || c_rd) begin
                  state <= S_BIT_Q0;
                  bcnt  <= 4'd0;
                  sda_o <= c_wr ? shreg[7] : 1'b1;
                end else begin
                  state <= S_STO_A;
                  sda_o <= 1'b0;
                end
              end
            end

            S_BIT_Q0: begin
              if (adv) begin
                state <= S_BIT_Q1;
                scl_o <= 1'b1;
              end
            end

            S_BIT_Q1: begin
              if (adv)
                state <= S_BIT_Q2;
            end

            S_BIT_Q2: begin
              if (adv) begin
                if (bcnt == 4'd8)
                  rxack <= sda_i;
                else if (c_rd)
                  shreg <= {shreg[6:0], sda_i};
                else
                  shreg <= {shreg[6:0], 1'b0};
                state <= S_BIT_Q3;
                scl_o <= 1'b0;
              end
            end

            S_BIT_Q3: begin
              if (adv) begin
                if (bcnt == 4'd8) begin
                  if (c_rd) rxr <= shreg;
                  if (c_sto) begin
                    state <= S_STO_A;
                    sda_o <= 1'b0;
                  end else begin
                    state <= S_IDLE;
                    if_   <= 1'b1;
                    tip   <= 1'b0;
                  end
                end else begin
                  bcnt  <= bcnt + 4'd1;
                  state <= S_BIT_Q0;
                  sda_o <= (bcnt == 4'd7) ? (c_wr | c_ack) : (c_wr ? shreg[7] : 1'b1);
                end
              end
            end

            S_STO_A: begin
              if (adv) begin
                state <= S_STO_B;
                scl_o <= 1'b1;
              end
            end

            S_STO_B: begin
              if (adv) begin
                state <= S_STO_C;
                sda_o <= 1'b1;
              end
            end

            S_STO_C: begin
              if (adv) begin
                state <= S_IDLE;
                if_   <= 1'b1;
                tip   <= 1'b0;
              end
            end

            default: state <= S_IDLE;
          endcase
        end
      end
    end
  end

endmodule
