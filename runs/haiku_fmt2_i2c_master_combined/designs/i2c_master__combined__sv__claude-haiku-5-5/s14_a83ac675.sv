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

  typedef enum logic [2:0] {S_IDLE, S_START, S_BYTE, S_STOP, S_WAIT} state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        rxack, busy, al, tip, iflag;
  logic [1:0]  q;
  logic [15:0] cnt;
  logic [3:0]  bitcnt;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        held;
  logic        sda_q;
  logic        acc;
  logic        active, cnt_en, qend, chk_arb, arb_ev, stop_bus, stop_det, arb_lost, start_det;
  logic        dbit;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign active   = (st == S_START) || (st == S_BYTE) || (st == S_STOP);
  assign cnt_en   = (~scl_o) | scl_i;
  assign qend     = active & cnt_en & (cnt == prer);

  assign start_det = scl_i & sda_q & ~sda_i;
  assign stop_bus  = scl_i & ~sda_q & sda_i;
  assign stop_det  = tip & (st != S_STOP) & stop_bus;

  assign chk_arb  = (st == S_BYTE) && ((bitcnt < 4'd8) ? c_wr : (c_rd & c_ack));
  assign arb_ev   = qend && (q == 2'd2) && chk_arb && sda_o && ~sda_i;
  assign arb_lost = arb_ev | stop_det;

  always_comb begin
    if (bitcnt < 4'd8) dbit = c_wr ? txr[3'd7 - bitcnt[2:0]] : 1'b1;
    else               dbit = c_rd ? c_ack : 1'b1;
  end

  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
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
        sda_o = dbit;
      end
      S_STOP: begin
        case (q)
          2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
          2'd1:    begin scl_o = 1'b0; sda_o = 1'b0; end
          2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
      end
      S_WAIT: begin
        scl_o = 1'b0;
        sda_o = 1'b1;
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  always_comb begin
    inta_o = iflag & ctr[6];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st     <= S_IDLE;
      prer   <= 16'hFFFF;
      ctr    <= 8'h00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      iflag  <= 1'b0;
      q      <= 2'd0;
      cnt    <= 16'd0;
      bitcnt <= 4'd0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      held   <= 1'b0;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      ack_o <= acc;
      sda_q <= sda_i;

      if (start_det)     busy <= 1'b1;
      else if (stop_bus) busy <= 1'b0;

      // register access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= dat_i;
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) iflag <= 1'b0;
              if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                if (dat_i[7]) al <= 1'b0;
                tip   <= 1'b1;
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                cnt   <= 16'd0;
                bitcnt <= 4'd0;
                if (dat_i[7]) begin
                  st <= S_START;
                  q  <= held ? 2'd0 : 2'd1;
                end else if (dat_i[5] | dat_i[4]) begin
                  st <= S_BYTE;
                  q  <= 2'd0;
                end else begin
                  st <= S_STOP;
                  q  <= 2'd0;
                end
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= ctr;
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // bit engine
      if (arb_lost) begin
        st    <= S_IDLE;
        held  <= 1'b0;
        tip   <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
        q     <= 2'd0;
        cnt   <= 16'd0;
      end else if (active) begin
        if (qend) begin
          cnt <= 16'd0;
          q   <= q + 2'd1;
          case (st)
            S_START: begin
              if (q == 2'd3) begin
                held <= 1'b1;
                if (c_rd | c_wr) begin
                  st     <= S_BYTE;
                  bitcnt <= 4'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_WAIT;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              end
            end
            S_BYTE: begin
              if (q == 2'd2) begin
                if (bitcnt < 4'd8) begin
                  if (c_rd) rxr[3'd7 - bitcnt[2:0]] <= sda_i;
                end else begin
                  if (c_wr) rxack <= sda_i;
                end
              end
              if (q == 2'd3) begin
                if (bitcnt == 4'd8) begin
                  if (c_sto) begin
                    st <= S_STOP;
                  end else begin
                    st    <= S_WAIT;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                  end
                end else begin
                  bitcnt <= bitcnt + 4'd1;
                end
              end
            end
            S_STOP: begin
              if (q == 2'd3) begin
                st    <= S_IDLE;
                held  <= 1'b0;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end
            default: ;
          endcase
        end else if (cnt_en) begin
          cnt <= cnt + 16'd1;
        end
      end else begin
        cnt <= 16'd0;
      end
    end
  end

endmodule
