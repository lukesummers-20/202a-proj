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
    IDLE, RS_SDA, RS_SCL, ST_WAIT, ST_START,
    B_LOW, B_SET, B_HOLD, B_H,
    SP_LOW, SP_SDA, SP_SCL, SP_END
  } state_t;

  state_t        state;
  logic [15:0]   prer;
  logic          ctr_en, ctr_ien;
  logic [7:0]    txr, rxr, shr, rxs;
  logic          if_r, tip, al, busy, rxack;
  logic          c_sto, c_rd, c_wr, c_ack, held;
  logic [3:0]    bitn;
  logic [15:0]   cnt;
  logic          scl_q, sda_q;
  logic          start_det, stop_det, lost, lost1, lost2, arb_en, stop_mask, acc;
  logic [7:0]    rd_mux;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign start_det = scl_i & scl_q & sda_q & ~sda_i;
  assign stop_det  = scl_i & scl_q & ~sda_q & sda_i;

  always_comb begin
    arb_en = (c_wr && (bitn < 4'd8)) || (c_rd && (bitn == 4'd8));
    lost1  = (state == B_H) && scl_i && sda_o && !sda_i && arb_en;
    case (state)
      IDLE, ST_WAIT, SP_LOW, SP_SDA, SP_SCL, SP_END: stop_mask = 1'b1;
      default: stop_mask = 1'b0;
    endcase
    lost2  = stop_det && !stop_mask;
    lost   = lost1 || lost2;
    inta_o = if_r & ctr_ien;
  end

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_r};
      default: rd_mux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= IDLE;
      prer    <= 16'hFFFF;
      ctr_en  <= 1'b0;
      ctr_ien <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shr     <= 8'h00;
      rxs     <= 8'h00;
      if_r    <= 1'b0;
      tip     <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      held    <= 1'b0;
      bitn    <= 4'd0;
      cnt     <= 16'd0;
      scl_q   <= 1'b1;
      sda_q   <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      // defaults
      ack_o <= acc;
      scl_q <= scl_i;
      sda_q <= sda_i;
      if (cnt != 16'd0) cnt <= cnt - 16'd1;

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // register bus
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
            3'd4: begin
              if (dat_i[0]) if_r <= 1'b0;
              if (ctr_en && (dat_i[6] || dat_i[5] || dat_i[4]) && state == IDLE) begin
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                shr   <= txr;
                bitn  <= 4'd0;
                cnt   <= prer;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[5] || dat_i[4]) begin
                  tip <= 1'b1;
                  if (dat_i[7] || !held) begin
                    if (held) begin
                      sda_o <= 1'b1;
                      state <= RS_SDA;
                    end else begin
                      state <= ST_WAIT;
                    end
                  end else begin
                    state <= B_LOW;
                  end
                end else begin
                  // STOP only
                  if (held) begin
                    state <= SP_LOW;
                  end else begin
                    if_r <= 1'b1;
                  end
                end
              end
            end
            default: ;
          endcase
        end
      end

      // core state machine
      case (state)
        IDLE: ;
        RS_SDA: begin
          if (cnt == 16'd0) begin
            scl_o <= 1'b1;
            state <= RS_SCL;
            cnt   <= prer;
          end
        end
        RS_SCL: begin
          if (!scl_i) cnt <= prer;
          else if (cnt == 16'd0) begin
            sda_o <= 1'b0;
            state <= ST_START;
            cnt   <= prer;
          end
        end
        ST_WAIT: begin
          if (!(scl_i && sda_i)) cnt <= prer;
          else if (cnt == 16'd0) begin
            sda_o <= 1'b0;
            state <= ST_START;
            cnt   <= prer;
          end
        end
        ST_START: begin
          if (cnt == 16'd0) begin
            scl_o <= 1'b0;
            state <= B_LOW;
            cnt   <= prer;
          end
        end
        B_LOW: begin
          if (cnt == 16'd0) begin
            if (c_wr) begin
              sda_o <= (bitn == 4'd8) ? 1'b1 : shr[7];
              if (bitn < 4'd8) shr <= {shr[6:0], 1'b0};
            end else begin
              sda_o <= (bitn == 4'd8) ? c_ack : 1'b1;
            end
            state <= B_SET;
            cnt   <= prer;
          end
        end
        B_SET: begin
          if (cnt == 16'd0) begin
            state <= B_HOLD;
            cnt   <= prer;
          end
        end
        B_HOLD: begin
          if (cnt == 16'd0) begin
            scl_o <= 1'b1;
            state <= B_H;
            cnt   <= prer;
          end
        end
        B_H: begin
          if (!scl_i) cnt <= prer;
          else if (cnt == 16'd0) begin
            if (c_rd && bitn < 4'd8) rxs <= {rxs[6:0], sda_i};
            if (c_wr && bitn == 4'd8) rxack <= sda_i;
            scl_o <= 1'b0;
            cnt   <= prer;
            if (bitn < 4'd8) begin
              bitn  <= bitn + 4'd1;
              state <= B_LOW;
            end else if (c_sto) begin
              state <= SP_LOW;
            end else begin
              state <= IDLE;
              held  <= 1'b1;
              tip   <= 1'b0;
              if_r  <= 1'b1;
              if (c_rd) rxr <= rxs;
            end
          end
        end
        SP_LOW: begin
          if (cnt == 16'd0) begin
            sda_o <= 1'b0;
            state <= SP_SDA;
            cnt   <= prer;
          end
        end
        SP_SDA: begin
          if (cnt == 16'd0) begin
            scl_o <= 1'b1;
            state <= SP_SCL;
            cnt   <= prer;
          end
        end
        SP_SCL: begin
          if (!scl_i) cnt <= prer;
          else if (cnt == 16'd0) begin
            sda_o <= 1'b1;
            state <= SP_END;
            cnt   <= prer;
          end
        end
        SP_END: begin
          if (cnt == 16'd0) begin
            state <= IDLE;
            held  <= 1'b0;
            tip   <= 1'b0;
            if_r  <= 1'b1;
            if (c_rd) rxr <= rxs;
          end
        end
        default: state <= IDLE;
      endcase

      // arbitration lost overrides everything
      if (lost) begin
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        state <= IDLE;
        held  <= 1'b0;
        tip   <= 1'b0;
        al    <= 1'b1;
        if_r  <= 1'b1;
      end
    end
  end

endmodule
