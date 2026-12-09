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
    S_IDLE, S_L0, S_STH, S_STS, S_STE, S_BYTE, S_SPL, S_SPH, S_SPE
  } state_t;

  state_t      state;
  state_t      first_st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, rsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        iflag, tip, al, busy, rxack, held;
  logic [1:0]  q;
  logic [3:0]  bitcnt;
  logic [15:0] cnt;
  logic        prev_scl, prev_sda;
  logic        tick, adv, scl_st, sda_st;
  logic        acc, arb_chk, lost_arb, lost_stop, start_det, stop_det;

  assign acc = cyc_i & stb_i & ~ack_o;

  // bus-level event detection
  assign start_det = scl_i & prev_scl & prev_sda & ~sda_i;
  assign stop_det  = scl_i & prev_scl & ~prev_sda & sda_i;

  // tick every P clk cycles while a command is active
  assign tick = (state != S_IDLE) && (cnt == prer);
  // a phase advances on a tick; in high phases the core also waits for scl_i
  assign adv  = tick && (!scl_st || scl_i);

  assign arb_chk   = (c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8) && c_ack);
  assign lost_arb  = adv && (state == S_BYTE) && (q == 2'd2) && sda_st && ~sda_i && arb_chk;
  assign lost_stop = stop_det && ((state == S_L0) || (state == S_STH) || (state == S_STS) ||
                                  (state == S_STE) || (state == S_BYTE));

  // output waveform generation (function of state)
  always_comb begin
    scl_st = 1'b1;
    sda_st = 1'b1;
    case (state)
      S_IDLE: begin
        scl_st = ~held;
        sda_st = 1'b1;
      end
      S_L0: begin
        scl_st = 1'b0;
        sda_st = 1'b1;
      end
      S_STH: begin
        scl_st = 1'b1;
        sda_st = 1'b1;
      end
      S_STS: begin
        scl_st = 1'b1;
        sda_st = 1'b0;
      end
      S_STE: begin
        scl_st = 1'b0;
        sda_st = 1'b0;
      end
      S_BYTE: begin
        scl_st = (q == 2'd1) || (q == 2'd2);
        if (c_wr)
          sda_st = (bitcnt == 4'd8) ? 1'b1 : txr[3'd7 - bitcnt[2:0]];
        else
          sda_st = (bitcnt == 4'd8) ? c_ack : 1'b1;
      end
      S_SPL: begin
        scl_st = 1'b0;
        sda_st = 1'b0;
      end
      S_SPH: begin
        scl_st = 1'b1;
        sda_st = 1'b0;
      end
      S_SPE: begin
        scl_st = 1'b1;
        sda_st = 1'b1;
      end
      default: begin
        scl_st = 1'b1;
        sda_st = 1'b1;
      end
    endcase
  end

  assign scl_o = scl_st;
  assign sda_o = sda_st;

  // first state of a command, selected from the CR value being written
  always_comb begin
    if (dat_i[7])
      first_st = held ? S_L0 : S_STH;
    else if (dat_i[5] | dat_i[4])
      first_st = held ? S_BYTE : S_L0;
    else
      first_st = held ? S_SPL : S_L0;
  end

  always_comb begin
    inta_o = iflag & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rsh      <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      iflag    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      held     <= 1'b0;
      state    <= S_IDLE;
      q        <= 2'd0;
      bitcnt   <= 4'd0;
      cnt      <= 16'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;

      // prescaler
      if ((state == S_IDLE) || tick || (scl_st && !scl_i))
        cnt <= 16'd0;
      else
        cnt <= cnt + 16'd1;

      // bus-activity tracking
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // register reads
      if (acc && !we_i) begin
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en, ien, 6'b000000};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
          default: dat_o <= 8'h00;
        endcase
      end

      // register writes
      if (acc && we_i) begin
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
              iflag <= 1'b0;
            if ((dat_i[6] | dat_i[5] | dat_i[4]) && en && (state == S_IDLE)) begin
              c_sta <= dat_i[7];
              c_sto <= dat_i[6];
              c_rd  <= dat_i[5];
              c_wr  <= dat_i[4];
              c_ack <= dat_i[3];
              tip   <= 1'b1;
              if (dat_i[7])
                al <= 1'b0;
              state <= first_st;
            end
          end
          default: ;
        endcase
      end

      // command sequencer
      if (state != S_BYTE) begin
        q      <= 2'd0;
        bitcnt <= 4'd0;
      end

      if (lost_arb || lost_stop) begin
        // arbitration lost: release both lines, abandon command
        state <= S_IDLE;
        tip   <= 1'b0;
        iflag <= 1'b1;
        al    <= 1'b1;
        held  <= 1'b0;
      end else if (state != S_IDLE) begin
        case (state)
          S_L0: begin
            if (adv)
              state <= c_sta ? S_STH : ((c_rd | c_wr) ? S_BYTE : S_SPL);
          end
          S_STH: begin
            if (adv) state <= S_STS;
          end
          S_STS: begin
            if (adv) state <= S_STE;
          end
          S_STE: begin
            if (adv) state <= S_BYTE;
          end
          S_BYTE: begin
            if (adv) begin
              case (q)
                2'd0: q <= 2'd1;
                2'd1: q <= 2'd2;
                2'd2: begin
                  q <= 2'd3;
                  if (c_rd && (bitcnt < 4'd8))
                    rsh <= {rsh[6:0], sda_i};
                  if (c_wr && (bitcnt == 4'd8))
                    rxack <= sda_i;
                end
                default: begin
                  q <= 2'd0;
                  if (bitcnt == 4'd8) begin
                    if (c_rd)
                      rxr <= rsh;
                    if (c_sto) begin
                      state <= S_SPL;
                    end else begin
                      state <= S_IDLE;
                      tip   <= 1'b0;
                      iflag <= 1'b1;
                      held  <= 1'b1;
                    end
                  end else begin
                    bitcnt <= bitcnt + 4'd1;
                  end
                end
              endcase
            end
          end
          S_SPL: begin
            if (adv) state <= S_SPH;
          end
          S_SPH: begin
            if (adv) state <= S_SPE;
          end
          S_SPE: begin
            if (adv) begin
              state <= S_IDLE;
              tip   <= 1'b0;
              iflag <= 1'b1;
              held  <= 1'b0;
            end
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
