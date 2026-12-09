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
    S_HOLD   = 4'd1,
    S_RELSDA = 4'd2,
    S_RELSCL = 4'd3,
    S_STARTC = 4'd4,
    S_STARTL = 4'd5,
    S_BLO    = 4'd6,
    S_BHI    = 4'd7,
    S_STOPA  = 4'd8,
    S_STOPB  = 4'd9,
    S_STOPC  = 4'd10
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, txsh;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        tip, al, busy, rxack, iflag;
  logic [15:0] cnt;
  logic [3:0]  bitcnt;
  logic        sub;
  logic        prev_scl, prev_sda;
  logic [7:0]  rd_val;
  logic        tick, acc, cmd_acc, bus_start, bus_stop, in_cmd, hi_done, al_cond;
  logic        bit_out, ready;

  assign acc     = cyc_i & stb_i & ~ack_o;
  assign ready   = (state == S_IDLE) || (state == S_HOLD);
  assign cmd_acc = acc & we_i & (adr_i == 3'd4) & en &
                   (dat_i[6] | dat_i[5] | dat_i[4]) & ready;
  assign tick    = (cnt == prer);

  assign bus_start = scl_i & prev_scl & prev_sda & ~sda_i;
  assign bus_stop  = scl_i & prev_scl & ~prev_sda & sda_i;

  assign in_cmd = (state == S_RELSDA) || (state == S_RELSCL) ||
                  (state == S_STARTC) || (state == S_STARTL) ||
                  (state == S_BLO)    || (state == S_BHI);

  assign hi_done = (state == S_BHI) && scl_i && tick && sub;

  assign al_cond = (in_cmd && bus_stop) ||
                   (hi_done && ((c_wr && !bitcnt[3] && txsh[7] && !sda_i) ||
                                (c_rd && bitcnt[3] && c_ack && !sda_i)));

  // read-data mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {en, ien, 6'b0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_val = 8'h00;
    endcase
  end

  // data/ack bit value driven during BLO/BHI
  always_comb begin
    if (c_rd)
      bit_out = bitcnt[3] ? c_ack : 1'b1;
    else
      bit_out = bitcnt[3] ? 1'b1 : txsh[7];
  end

  // open-drain contributions decoded from state
  always_comb begin
    case (state)
      S_IDLE, S_RELSCL, S_STARTC, S_BHI, S_STOPB, S_STOPC: scl_o = 1'b1;
      default:                                             scl_o = 1'b0;
    endcase
    case (state)
      S_STARTC, S_STARTL, S_STOPA, S_STOPB: sda_o = 1'b0;
      S_BLO, S_BHI:                         sda_o = bit_out;
      default:                              sda_o = 1'b1;
    endcase
  end

  always_comb inta_o = iflag & ien;

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      txsh     <= 8'h00;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      iflag    <= 1'b0;
      cnt      <= 16'd0;
      bitcnt   <= 4'd0;
      sub      <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;
      if (acc) dat_o <= rd_val;

      // register bus writes
      if (acc & we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: if (dat_i[0]) iflag <= 1'b0;
          default: ;
        endcase
      end

      // bus busy tracking
      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      if (cmd_acc) begin
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        txsh   <= txr;
        bitcnt <= 4'd0;
        sub    <= 1'b0;
        cnt    <= 16'd0;
        if (dat_i[7])
          state <= (state == S_HOLD) ? S_RELSDA : S_RELSCL;
        else if (dat_i[5] | dat_i[4])
          state <= S_BLO;
        else
          state <= S_STOPA;
      end else if (al_cond) begin
        state  <= S_IDLE;
        tip    <= 1'b0;
        al     <= 1'b1;
        iflag  <= 1'b1;
        cnt    <= 16'd0;
        sub    <= 1'b0;
        bitcnt <= 4'd0;
      end else begin
        case (state)
          S_IDLE: begin
            cnt <= 16'd0;
            sub <= 1'b0;
          end

          S_HOLD: begin
            cnt <= 16'd0;
            sub <= 1'b0;
          end

          S_RELSDA: begin
            if (tick) begin
              state <= S_RELSCL;
              cnt   <= 16'd0;
            end else cnt <= cnt + 16'd1;
          end

          S_RELSCL: begin
            if (scl_i) begin
              if (tick) begin
                state <= S_STARTC;
                cnt   <= 16'd0;
              end else cnt <= cnt + 16'd1;
            end
          end

          S_STARTC: begin
            if (scl_i) begin
              if (tick) begin
                state <= S_STARTL;
                cnt   <= 16'd0;
              end else cnt <= cnt + 16'd1;
            end
          end

          S_STARTL: begin
            if (tick) begin
              cnt <= 16'd0;
              if (c_wr | c_rd)
                state <= S_BLO;
              else if (c_sto)
                state <= S_STOPA;
              else begin
                state <= S_HOLD;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end
            end else cnt <= cnt + 16'd1;
          end

          S_BLO: begin
            if (tick) begin
              cnt <= 16'd0;
              if (!sub) sub <= 1'b1;
              else begin
                sub   <= 1'b0;
                state <= S_BHI;
              end
            end else cnt <= cnt + 16'd1;
          end

          S_BHI: begin
            if (scl_i) begin
              if (tick) begin
                cnt <= 16'd0;
                if (!sub) sub <= 1'b1;
                else begin
                  sub <= 1'b0;
                  // sample sda_i while clock is high
                  if (c_rd && !bitcnt[3])
                    rxr <= {rxr[6:0], sda_i};
                  if (c_wr && !bitcnt[3])
                    txsh <= {txsh[6:0], 1'b0};
                  if (c_wr && bitcnt[3])
                    rxack <= sda_i;
                  if (!bitcnt[3]) begin
                    bitcnt <= bitcnt + 4'd1;
                    state  <= S_BLO;
                  end else begin
                    bitcnt <= 4'd0;
                    if (c_sto)
                      state <= S_STOPA;
                    else begin
                      state <= S_HOLD;
                      iflag <= 1'b1;
                      tip   <= 1'b0;
                    end
                  end
                end
              end else cnt <= cnt + 16'd1;
            end
          end

          S_STOPA: begin
            if (tick) begin
              state <= S_STOPB;
              cnt   <= 16'd0;
            end else cnt <= cnt + 16'd1;
          end

          S_STOPB: begin
            if (scl_i) begin
              if (tick) begin
                state <= S_STOPC;
                cnt   <= 16'd0;
              end else cnt <= cnt + 16'd1;
            end
          end

          S_STOPC: begin
            if (scl_i) begin
              if (tick) begin
                state <= S_IDLE;
                cnt   <= 16'd0;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end else cnt <= cnt + 16'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
