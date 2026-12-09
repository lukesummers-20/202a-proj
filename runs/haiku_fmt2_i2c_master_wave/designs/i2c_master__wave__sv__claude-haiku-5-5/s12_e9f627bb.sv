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

  typedef enum logic [1:0] {S_IDLE, S_START, S_BYTE, S_STOP} state_t;

  state_t      state;
  logic [1:0]  q;
  logic [3:0]  bitcnt;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic [7:0]  ctr, txr, rxr, sr, rd_data;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        tip, if_flag, al, busy, rx_ack, held, sda_prev;
  logic        en, ien;
  logic        sda_bit, hi_phase, at_end;
  logic        bus_start, bus_stop, al_chk, abort;

  assign en = ctr[7];
  assign ien = ctr[6];
  assign sr = {rx_ack, busy, al, 3'b000, tip, if_flag};

  always_comb begin
    inta_o = if_flag & ien;
  end

  always_comb begin
    case (adr_i)
      3'd0:    rd_data = prer[7:0];
      3'd1:    rd_data = prer[15:8];
      3'd2:    rd_data = ctr;
      3'd3:    rd_data = rxr;
      3'd4:    rd_data = sr;
      default: rd_data = 8'h00;
    endcase
  end

  // data bit / ack bit driven during BYTE state
  always_comb begin
    if (bitcnt < 4'd8)
      sda_bit = c_wr ? txr[~bitcnt[2:0]] : 1'b1;
    else
      sda_bit = c_wr ? 1'b1 : c_ack;
  end

  // phases in which the clock is counted only while scl_i is high
  always_comb begin
    case (state)
      S_START: hi_phase = (q == 2'd1) || (q == 2'd2);
      S_BYTE:  hi_phase = (q == 2'd2);
      S_STOP:  hi_phase = (q != 2'd0);
      default: hi_phase = 1'b0;
    endcase
  end

  assign at_end    = (cnt == prer) && (!hi_phase || scl_i);
  assign bus_start = scl_i & sda_prev & ~sda_i;
  assign bus_stop  = scl_i & ~sda_prev & sda_i;
  assign al_chk    = (state == S_BYTE) && (q == 2'd2) && at_end && sda_bit && ~sda_i &&
                     ((bitcnt < 4'd8) ? c_wr : c_rd);
  assign abort     = (state != S_IDLE) && ((bus_stop && (state != S_STOP)) || al_chk);

  // line outputs, derived from the sequencer state
  always_comb begin
    case (state)
      S_IDLE: begin
        scl_o = ~held;
        sda_o = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
          2'd1:    begin scl_o = 1'b1; sda_o = 1'b1; end
          2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b0; sda_o = 1'b0; end
        endcase
      end
      S_BYTE: begin
        scl_o = (q == 2'd2);
        sda_o = sda_bit;
      end
      S_STOP: begin
        case (q)
          2'd0:    begin scl_o = 1'b0; sda_o = 1'b0; end
          2'd1:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      dat_o   <= 8'h00;
      ack_o   <= 1'b0;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      tip     <= 1'b0;
      if_flag <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rx_ack  <= 1'b0;
      held    <= 1'b0;
      sda_prev <= 1'b1;
      state   <= S_IDLE;
      q       <= 2'd0;
      bitcnt  <= 4'd0;
      cnt     <= 16'd0;
    end else begin
      sda_prev <= sda_i;
      ack_o    <= cyc_i & stb_i & ~ack_o;

      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // register bus access, executed exactly once per access
      if (cyc_i && stb_i && !ack_o) begin
        dat_o <= rd_data;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= dat_i;
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0])
                if_flag <= 1'b0;
              if (en && (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4])) begin
                c_sta  <= dat_i[7];
                c_sto  <= dat_i[6];
                c_rd   <= dat_i[5];
                c_wr   <= dat_i[4];
                c_ack  <= dat_i[3];
                tip    <= 1'b1;
                if (dat_i[7])
                  al <= 1'b0;
                q      <= 2'd0;
                bitcnt <= 4'd0;
                if (dat_i[7])
                  state <= S_START;
                else if (dat_i[5] || dat_i[4])
                  state <= S_BYTE;
                else
                  state <= S_STOP;
              end
            end
            default: ;
          endcase
        end
      end

      // command sequencer
      if (abort) begin
        state   <= S_IDLE;
        q       <= 2'd0;
        bitcnt  <= 4'd0;
        held    <= 1'b0;
        tip     <= 1'b0;
        al      <= 1'b1;
        if_flag <= 1'b1;
      end else if ((state != S_IDLE) && at_end) begin
        case (state)
          S_START: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (c_wr || c_rd) begin
                state  <= S_BYTE;
                bitcnt <= 4'd0;
              end else if (c_sto) begin
                state <= S_STOP;
              end else begin
                state   <= S_IDLE;
                tip     <= 1'b0;
                if_flag <= 1'b1;
                held    <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_BYTE: begin
            if (q == 2'd2) begin
              if ((bitcnt < 4'd8) && c_rd)
                rxr <= {rxr[6:0], sda_i};
              if ((bitcnt == 4'd8) && c_wr)
                rx_ack <= sda_i;
            end
            if (q == 2'd3) begin
              q <= 2'd0;
              if (bitcnt == 4'd8) begin
                bitcnt <= 4'd0;
                if (c_sto) begin
                  state <= S_STOP;
                end else begin
                  state   <= S_IDLE;
                  tip     <= 1'b0;
                  if_flag <= 1'b1;
                  held    <= 1'b1;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_STOP: begin
            if (q == 2'd2) begin
              state   <= S_IDLE;
              q       <= 2'd0;
              tip     <= 1'b0;
              if_flag <= 1'b1;
              held    <= 1'b0;
            end else begin
              q <= q + 2'd1;
            end
          end

          default: ;
        endcase
      end

      // phase timer: counts clk cycles; in high phases only while scl_i is high
      if (abort || at_end || (state == S_IDLE))
        cnt <= 16'd0;
      else if (!hi_phase || scl_i)
        cnt <= cnt + 16'd1;
    end
  end

endmodule
