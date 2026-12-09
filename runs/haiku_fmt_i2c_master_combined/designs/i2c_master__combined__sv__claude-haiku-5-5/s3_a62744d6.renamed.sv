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
    S_IDLE   = 4'd0,
    S_RS_L   = 4'd1,
    S_RS_H   = 4'd2,
    S_ST     = 4'd3,
    S_BL1    = 4'd4,
    S_BL2    = 4'd5,
    S_BH1    = 4'd6,
    S_BH2    = 4'd7,
    S_END_L1 = 4'd8,
    S_END_L2 = 4'd9,
    S_STO_H  = 4'd10,
    S_STO_R  = 4'd11,
    S_DONE   = 4'd12
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, shreg;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        rxack, busy, al, tip, if_flag_q, held;
  logic [15:0] cnt;
  logic [3:0]  bcnt;
  logic        sda_prev, scl_prev;

  logic valid_acc, cmd_req, tick, start_det, stop_det, bit_tgt;
  logic bh2_done, al_now;

  always_comb begin
    valid_acc = cyc_i & stb_i & ~ack_o;
    tick      = (cnt == prer);
    start_det = scl_i & scl_prev & sda_prev & ~sda_i;
    stop_det  = scl_i & scl_prev & ~sda_prev & sda_i;
    cmd_req   = valid_acc & we_i & (adr_i == 3'd4) & en &
                (dat_i[6] | dat_i[5] | dat_i[4]) & (state == S_IDLE);
    if (cmd_wr) begin
      if (bcnt < 4'd8) bit_tgt = txr[3'd7 - bcnt[2:0]];
      else             bit_tgt = 1'b1;
    end else if (cmd_rd) begin
      if (bcnt < 4'd8) bit_tgt = 1'b1;
      else             bit_tgt = cmd_ack;
    end else begin
      bit_tgt = 1'b1;
    end
    bh2_done = (state == S_BH2) & scl_i & tick;
    al_now   = (bh2_done & sda_o & ~sda_i &
                ((cmd_wr & (bcnt < 4'd8)) | (cmd_rd & (bcnt == 4'd8)))) |
               (stop_det & (state != S_IDLE) & (state != S_DONE) &
                (state != S_STO_H) & (state != S_STO_R));
  end

  always_ff @(posedge clk) begin
    scl_prev <= scl_i;
    sda_prev <= sda_i;
    if (rst) begin
      prer <= 16'hFFFF; en <= 1'b0; ien <= 1'b0;
      txr <= 8'h00; rxr <= 8'h00; shreg <= 8'h00;
      cmd_sta <= 1'b0; cmd_sto <= 1'b0; cmd_rd <= 1'b0; cmd_wr <= 1'b0; cmd_ack <= 1'b0;
      rxack <= 1'b0; busy <= 1'b0; al <= 1'b0; tip <= 1'b0; if_flag_q <= 1'b0; held <= 1'b0;
      cnt <= 16'd0; bcnt <= 4'd0; state <= S_IDLE;
      scl_o <= 1'b1; sda_o <= 1'b1; ack_o <= 1'b0; dat_o <= 8'h00; inta_o <= 1'b0;
    end else begin
      ack_o  <= valid_acc;
      inta_o <= if_flag_q & ien;
      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // register bus
      if (valid_acc) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b0};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, if_flag_q};
          default: dat_o <= 8'h00;
        endcase
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
            3'd3: txr <= dat_i;
            3'd4: if (dat_i[0]) if_flag_q <= 1'b0;
            default: ;
          endcase
        end
      end

      // core state machine
      if (state == S_IDLE) begin
        if (held) begin
          scl_o <= 1'b0;
        end else begin
          scl_o <= 1'b1;
          sda_o <= 1'b1;
        end
        if (cmd_req) begin
          cmd_sta <= dat_i[7]; cmd_sto <= dat_i[6]; cmd_rd <= dat_i[5];
          cmd_wr  <= dat_i[4]; cmd_ack <= dat_i[3];
          if (dat_i[7]) al <= 1'b0;
          tip  <= dat_i[5] | dat_i[4];
          bcnt <= 4'd0;
          cnt  <= 16'd0;
          if (dat_i[7])                state <= held ? S_RS_L : S_RS_H;
          else if (dat_i[5] | dat_i[4]) state <= S_BL1;
          else                          state <= S_END_L1;
        end
      end else if (al_now) begin
        state <= S_IDLE;
        al    <= 1'b1;
        if_flag_q   <= 1'b1;
        tip   <= 1'b0;
        held  <= 1'b0;
        cnt   <= 16'd0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
      end else begin
        case (state)
          S_RS_L: begin
            scl_o <= 1'b0; sda_o <= 1'b1;
            if (tick) begin cnt <= 16'd0; state <= S_RS_H; end
            else cnt <= cnt + 1'b1;
          end
          S_RS_H: begin
            scl_o <= 1'b1; sda_o <= 1'b1;
            if (!scl_i) cnt <= 16'd0;
            else if (tick) begin cnt <= 16'd0; state <= S_ST; end
            else cnt <= cnt + 1'b1;
          end
          S_ST: begin
            scl_o <= 1'b1; sda_o <= 1'b0; held <= 1'b1;
            if (!scl_i) cnt <= 16'd0;
            else if (tick) begin cnt <= 16'd0; state <= S_BL1; end
            else cnt <= cnt + 1'b1;
          end
          S_BL1: begin
            scl_o <= 1'b0;
            if (tick) begin cnt <= 16'd0; state <= S_BL2; end
            else cnt <= cnt + 1'b1;
          end
          S_BL2: begin
            scl_o <= 1'b0; sda_o <= bit_tgt;
            if (tick) begin cnt <= 16'd0; state <= S_BH1; end
            else cnt <= cnt + 1'b1;
          end
          S_BH1: begin
            scl_o <= 1'b1;
            if (!scl_i) cnt <= 16'd0;
            else if (tick) begin cnt <= 16'd0; state <= S_BH2; end
            else cnt <= cnt + 1'b1;
          end
          S_BH2: begin
            scl_o <= 1'b1;
            if (!scl_i) cnt <= 16'd0;
            else if (tick) begin
              cnt <= 16'd0;
              if (cmd_rd && (bcnt < 4'd8)) shreg <= {shreg[6:0], sda_i};
              if (cmd_wr && (bcnt == 4'd8)) rxack <= sda_i;
              if (bcnt == 4'd8) begin
                state <= cmd_sto ? S_END_L1 : S_DONE;
              end else begin
                bcnt  <= bcnt + 1'b1;
                state <= S_BL1;
              end
            end else cnt <= cnt + 1'b1;
          end
          S_END_L1: begin
            scl_o <= 1'b0;
            if (tick) begin cnt <= 16'd0; state <= S_END_L2; end
            else cnt <= cnt + 1'b1;
          end
          S_END_L2: begin
            scl_o <= 1'b0; sda_o <= 1'b0;
            if (tick) begin cnt <= 16'd0; state <= S_STO_H; end
            else cnt <= cnt + 1'b1;
          end
          S_STO_H: begin
            scl_o <= 1'b1; sda_o <= 1'b0;
            if (!scl_i) cnt <= 16'd0;
            else if (tick) begin cnt <= 16'd0; state <= S_STO_R; end
            else cnt <= cnt + 1'b1;
          end
          S_STO_R: begin
            scl_o <= 1'b1; sda_o <= 1'b1;
            if (tick) begin cnt <= 16'd0; state <= S_DONE; end
            else cnt <= cnt + 1'b1;
          end
          S_DONE: begin
            if_flag_q <= 1'b1;
            tip <= 1'b0;
            cnt <= 16'd0;
            if (cmd_rd) rxr <= shreg;
            if (cmd_sto) begin
              scl_o <= 1'b1; sda_o <= 1'b1; held <= 1'b0;
            end else begin
              scl_o <= 1'b0;
            end
            state <= S_IDLE;
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
