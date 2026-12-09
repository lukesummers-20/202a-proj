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

  // Engine states: each state lasts one quarter of the SCL period (P clk cycles)
  typedef enum logic [3:0] {
    S_IDLE, S_HOLD,
    S_STA_A, S_STA_B, S_STA_C, S_STA_D,
    S_D0, S_D1, S_D2, S_D3,
    S_STO0, S_STO1, S_STO2
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  sh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitcnt;
  logic [15:0] cnt;
  logic        rxack, busy, al, tip, if_flag_q;
  logic        bus_held;
  logic        scl_prev, sda_prev;

  logic        acc;
  logic        ctr_en;
  logic        active;
  logic        in_sto;
  logic        data_sda;
  logic        scl_c, sda_c;
  logic        stall;
  logic        start_seen, stop_seen;
  logic        arb_chk;
  logic        al_ev;
  logic [7:0]  rd_mux;

  assign acc    = cyc_i && stb_i && !ack_o;
  assign ctr_en = ctr[7];
  assign active = (state != S_IDLE) && (state != S_HOLD);
  assign in_sto = (state == S_STO0) || (state == S_STO1) || (state == S_STO2);

  // Data line value during data/ninth bit states
  always_comb begin
    if (c_wr)
      data_sda = (bitcnt != 4'd8) ? sh[7] : 1'b1;
    else
      data_sda = (bitcnt != 4'd8) ? 1'b1 : c_ack;
  end

  // Output decode from state
  always_comb begin
    case (state)
      S_IDLE:  begin scl_c = 1'b1; sda_c = 1'b1; end
      S_HOLD:  begin scl_c = 1'b0; sda_c = c_rd ? c_ack : 1'b1; end
      S_STA_A: begin scl_c = 1'b0; sda_c = 1'b1; end
      S_STA_B: begin scl_c = 1'b1; sda_c = 1'b1; end
      S_STA_C: begin scl_c = 1'b1; sda_c = 1'b0; end
      S_STA_D: begin scl_c = 1'b0; sda_c = 1'b0; end
      S_D0:    begin scl_c = 1'b0; sda_c = data_sda; end
      S_D1:    begin scl_c = 1'b1; sda_c = data_sda; end
      S_D2:    begin scl_c = 1'b1; sda_c = data_sda; end
      S_D3:    begin scl_c = 1'b0; sda_c = data_sda; end
      S_STO0:  begin scl_c = 1'b0; sda_c = 1'b0; end
      S_STO1:  begin scl_c = 1'b1; sda_c = 1'b0; end
      S_STO2:  begin scl_c = 1'b1; sda_c = 1'b1; end
      default: begin scl_c = 1'b1; sda_c = 1'b1; end
    endcase
  end

  assign scl_o = scl_c;
  assign sda_o = sda_c;
  assign inta_o = if_flag_q && ctr[6];

  // Clock stretching detection and bus condition detection
  assign stall      = scl_c && !scl_i;
  assign start_seen = scl_i && scl_prev && !sda_i && sda_prev;
  assign stop_seen  = scl_i && scl_prev && sda_i && !sda_prev;

  // Arbitration checks
  assign arb_chk = (state == S_D2) &&
                   ((c_wr && (bitcnt != 4'd8) && sh[7]) ||
                    (c_rd && (bitcnt == 4'd8) && c_ack)) &&
                   !sda_i;
  assign al_ev = active && (arb_chk || (stop_seen && !in_sto));

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_flag_q};
      default: rd_mux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      bitcnt   <= 4'd0;
      cnt      <= 16'd0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      if_flag_q      <= 1'b0;
      bus_held <= 1'b0;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      scl_prev <= scl_i;
      sda_prev <= sda_i;
      ack_o    <= acc;

      // Bus register access
      if (acc) begin
        dat_o <= rd_mux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) if_flag_q <= 1'b0;
              if (dat_i[7]) al  <= 1'b0;
              if (ctr_en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                c_sta  <= dat_i[7];
                c_sto  <= dat_i[6];
                c_rd   <= dat_i[5];
                c_wr   <= dat_i[4];
                c_ack  <= dat_i[3];
                bitcnt <= 4'd0;
                sh     <= txr;
                cnt    <= prer;
                if (dat_i[5] || dat_i[4]) tip <= 1'b1;
                if (dat_i[7])
                  state <= bus_held ? S_STA_A : S_STA_B;
                else if (dat_i[5] || dat_i[4])
                  state <= S_D0;
                else
                  state <= S_STO0;
              end
            end
            default: ;
          endcase
        end
      end

      // BUSY tracking from bus conditions
      if (start_seen)
        busy <= 1'b1;
      else if (stop_seen)
        busy <= 1'b0;

      // Command engine (executed after bus writes so completion takes priority)
      if (al_ev) begin
        al       <= 1'b1;
        if_flag_q      <= 1'b1;
        tip      <= 1'b0;
        state    <= S_IDLE;
        bus_held <= 1'b0;
      end else if (active) begin
        if (stall) begin
          cnt <= prer;
        end else if (cnt == 16'd0) begin
          cnt <= prer;
          case (state)
            S_STA_A: state <= S_STA_B;
            S_STA_B: state <= S_STA_C;
            S_STA_C: begin
              state    <= S_STA_D;
              bus_held <= 1'b1;
            end
            S_STA_D: state <= S_D0;
            S_D0:    state <= S_D1;
            S_D1:    state <= S_D2;
            S_D2: begin
              state <= S_D3;
              if (c_rd && (bitcnt != 4'd8))
                rxr <= {rxr[6:0], sda_i};
              if (c_wr && (bitcnt == 4'd8))
                rxack <= sda_i;
            end
            S_D3: begin
              if (bitcnt == 4'd8) begin
                if (c_sto) begin
                  state <= S_STO0;
                end else begin
                  state <= S_HOLD;
                  if_flag_q   <= 1'b1;
                  tip   <= 1'b0;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
                if (c_wr) sh <= {sh[6:0], 1'b0};
                state  <= S_D0;
              end
            end
            S_STO0: state <= S_STO1;
            S_STO1: state <= S_STO2;
            S_STO2: begin
              state    <= S_IDLE;
              if_flag_q      <= 1'b1;
              tip      <= 1'b0;
              bus_held <= 1'b0;
            end
            default: ;
          endcase
        end else begin
          cnt <= cnt - 16'd1;
        end
      end
    end
  end

endmodule
