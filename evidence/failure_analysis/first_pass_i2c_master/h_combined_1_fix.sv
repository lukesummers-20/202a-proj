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

  typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_ACK, S_STOP} state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, rsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, ifl, held;
  logic [2:0]  q;
  logic [15:0] cnt;
  logic [2:0]  bc;
  logic        ack_q;
  logic        sda_last;
  logic        prev_scl, prev_sda;

  logic acc, adv, at_end, samp, qend;
  logic bus_start, bus_stop;
  logic scl_pat, sda_pat;

  assign acc      = cyc_i & stb_i & ~ack_q;
  assign ack_o    = ack_q;
  assign inta_o   = ifl & ien;
  assign adv      = ~scl_pat | scl_i;          // count only while line is actually high when we release it
  assign at_end   = (cnt == prer);
  assign samp     = adv & at_end & (q == 3'd2);
  assign qend     = adv & at_end & ((state == S_STOP) ? (q == 3'd4) : (q == 3'd3));
  assign bus_start = scl_i & prev_scl & prev_sda & ~sda_i;
  assign bus_stop  = scl_i & prev_scl & ~prev_sda & sda_i;

  assign scl_o = scl_pat;
  assign sda_o = sda_pat;

  // Output patterns for the current state and quarter
  always_comb begin
    scl_pat = 1'b1;
    sda_pat = 1'b1;
    case (state)
      S_IDLE: begin
        scl_pat = ~held;
        sda_pat = held ? sda_last : 1'b1;
      end
      S_START: begin
        scl_pat = (q == 3'd0) ? ~held : (q != 3'd3);
        sda_pat = (q == 3'd0) | ((q == 3'd1) & held);
      end
      S_BIT: begin
        scl_pat = (q == 3'd1) | (q == 3'd2);
        sda_pat = c_rd ? 1'b1 : txr[bc];
      end
      S_ACK: begin
        scl_pat = (q == 3'd1) | (q == 3'd2);
        sda_pat = c_rd ? c_ack : 1'b1;
      end
      S_STOP: begin
        scl_pat = (q != 3'd0);
        sda_pat = (q == 3'd0) | (q == 3'd4);
      end
      default: begin
        scl_pat = 1'b1;
        sda_pat = 1'b1;
      end
    endcase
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
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      ifl      <= 1'b0;
      held     <= 1'b0;
      state    <= S_IDLE;
      q        <= 3'd0;
      cnt      <= 16'd0;
      bc       <= 3'd0;
      ack_q    <= 1'b0;
      sda_last <= 1'b1;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      dat_o    <= 8'h00;
    end else begin
      ack_q    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      sda_last <= sda_pat;

      // bus START / STOP observation
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // bit-level engine
      if (state != S_IDLE) begin
        if ((bus_stop && (state != S_STOP)) ||
            (samp && (state == S_BIT) && !c_rd && txr[bc] && !sda_i) ||
            (samp && (state == S_ACK) && c_rd && c_ack && !sda_i)) begin
          // arbitration lost
          state <= S_IDLE;
          held  <= 1'b0;
          tip   <= 1'b0;
          al    <= 1'b1;
          ifl   <= 1'b1;
          q     <= 3'd0;
          cnt   <= 16'd0;
        end else if (adv) begin
          if (at_end) cnt <= 16'd0;
          else        cnt <= cnt + 16'd1;

          if (samp) begin
            if ((state == S_BIT) && c_rd)  rsh   <= {rsh[6:0], sda_i};
            if ((state == S_ACK) && !c_rd) rxack <= sda_i;
          end

          if (qend) begin
            q <= 3'd0;
            case (state)
              S_START: begin
                held <= 1'b1;
                if (c_wr | c_rd) begin
                  state <= S_BIT;
                  bc    <= 3'd7;
                end else if (c_sto) begin
                  state <= S_STOP;
                end else begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  ifl   <= 1'b1;
                end
              end
              S_BIT: begin
                if (bc == 3'd0) state <= S_ACK;
                else            bc    <= bc - 3'd1;
              end
              S_ACK: begin
                if (c_rd) rxr <= rsh;
                if (c_sto) begin
                  state <= S_STOP;
                end else begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  ifl   <= 1'b1;
                end
              end
              S_STOP: begin
                held  <= 1'b0;
                state <= S_IDLE;
                tip   <= 1'b0;
                ifl   <= 1'b1;
              end
              default: state <= S_IDLE;
            endcase
          end else if (adv && at_end) begin
            q <= q + 3'd1;
          end
        end
      end

      // register bus access
      if (acc) begin
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en, ien, 6'b000000};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, ifl};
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
              if (dat_i[1] == 1'b0 && en && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                if (dat_i[7]) al <= 1'b0;
                tip   <= dat_i[5] | dat_i[4];
                bc    <= 3'd7;
                q     <= 3'd0;
                cnt   <= 16'd0;
                if (dat_i[7])
                  state <= S_START;
                else if (dat_i[5] | dat_i[4])
                  state <= S_BIT;
                else
                  state <= S_STOP;
              end
              if (dat_i[0]) ifl <= 1'b0;
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
