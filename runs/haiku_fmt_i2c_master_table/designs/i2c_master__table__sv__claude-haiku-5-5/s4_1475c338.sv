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
    S_IDLE  = 4'd0,
    S_RS    = 4'd1,   // repeated start prelude: scl low, sda released
    S_STA_A = 4'd2,   // scl released, sda released
    S_STA_B = 4'd3,   // scl high, sda low (START)
    S_STA_C = 4'd4,   // scl low, sda low
    S_L1    = 4'd5,   // scl low, data set
    S_L2    = 4'd6,   // scl low, data held
    S_H1    = 4'd7,   // scl high (waits for stretching)
    S_H2    = 4'd8,   // scl high, sample
    S_STO_A = 4'd9,   // scl low, sda low
    S_STO_B = 4'd10,  // scl high, sda low
    S_STO_C = 4'd11   // scl high, sda high (STOP)
  } state_t;

  state_t state;

  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  sh;
  logic [7:0]  sr;
  logic [7:0]  rd_mux;
  logic        rxack, busy, al, tip, iflag;
  logic        held, busy_cmd;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        prev_scl, prev_sda;

  logic hold, adv, acc, cmd_go, start_ev, stop_ev, in_sto, arb_lost;
  logic data_val, chk;

  assign acc      = cyc_i && stb_i && !ack_o;
  assign hold     = scl_o && !scl_i;
  assign adv      = (cnt == prer) && !hold;
  assign start_ev = scl_i && prev_scl && prev_sda && !sda_i;
  assign stop_ev  = scl_i && prev_scl && !prev_sda && sda_i;
  assign in_sto   = (state == S_STO_A) || (state == S_STO_B) || (state == S_STO_C);
  assign cmd_go   = acc && we_i && (adr_i == 3'd4) && ctr[7] &&
                    (dat_i[6] || dat_i[5] || dat_i[4]);
  assign arb_lost = busy_cmd &&
                    ((((state == S_H1) || (state == S_H2)) && chk && scl_i && !sda_i) ||
                     (stop_ev && !in_sto && (state != S_IDLE)));

  always_comb begin
    data_val = (bcnt == 4'd8) ? (cmd_rd ? cmd_ack : 1'b1) : (cmd_wr ? sh[7] : 1'b1);
    chk      = ((bcnt != 4'd8) && cmd_wr && sh[7]) || ((bcnt == 4'd8) && cmd_rd && cmd_ack);
    scl_o    = 1'b1;
    sda_o    = 1'b1;
    case (state)
      S_IDLE:  begin scl_o = !held; sda_o = 1'b1; end
      S_RS:    begin scl_o = 1'b0; sda_o = 1'b1; end
      S_STA_A: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_STA_B: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STA_C: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_L1:    begin scl_o = 1'b0; sda_o = data_val; end
      S_L2:    begin scl_o = 1'b0; sda_o = data_val; end
      S_H1:    begin scl_o = 1'b1; sda_o = data_val; end
      S_H2:    begin scl_o = 1'b1; sda_o = data_val; end
      S_STO_A: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO_B: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO_C: begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_comb begin
    sr = {rxack, busy, al, 3'b000, tip, iflag};
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = sr;
      default: rd_mux = 8'h00;
    endcase
  end

  assign inta_o = iflag && ctr[6];

  always_ff @(posedge clk) begin
    if (rst) begin
      prer      <= 16'hFFFF;
      ctr       <= 8'h00;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      sh        <= 8'h00;
      rxack     <= 1'b0;
      busy      <= 1'b0;
      al        <= 1'b0;
      tip       <= 1'b0;
      iflag     <= 1'b0;
      held      <= 1'b0;
      busy_cmd  <= 1'b0;
      cmd_sta   <= 1'b0;
      cmd_sto   <= 1'b0;
      cmd_rd    <= 1'b0;
      cmd_wr    <= 1'b0;
      cmd_ack   <= 1'b0;
      bcnt      <= 4'd0;
      cnt       <= 16'd0;
      prev_scl  <= 1'b1;
      prev_sda  <= 1'b1;
      state     <= S_IDLE;
      ack_o     <= 1'b0;
      dat_o     <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;
      if (acc) dat_o <= rd_mux;

      // bus condition monitor
      if (start_ev)     busy <= 1'b1;
      else if (stop_ev) busy <= 1'b0;

      // register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= dat_i;
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[0]) iflag <= 1'b0;
          end
          default: ;
        endcase
      end

      // prescale counter
      if (adv || hold || cmd_go || arb_lost) cnt <= 16'd0;
      else                                   cnt <= cnt + 16'd1;

      // command sequencer
      if (arb_lost) begin
        state    <= S_IDLE;
        held     <= 1'b0;
        busy_cmd <= 1'b0;
        tip      <= 1'b0;
        al       <= 1'b1;
        iflag    <= 1'b1;
      end else if (cmd_go) begin
        busy_cmd <= 1'b1;
        tip      <= 1'b1;
        cmd_sta  <= dat_i[7];
        cmd_sto  <= dat_i[6];
        cmd_rd   <= dat_i[5];
        cmd_wr   <= dat_i[4];
        cmd_ack  <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        sh       <= txr;
        bcnt     <= 4'd0;
        if (dat_i[7])
          state <= held ? S_RS : S_STA_A;
        else if (dat_i[5] || dat_i[4])
          state <= S_L1;
        else
          state <= S_STO_A;
      end else if (adv) begin
        case (state)
          S_RS:    state <= S_STA_A;
          S_STA_A: state <= S_STA_B;
          S_STA_B: state <= S_STA_C;
          S_STA_C: begin
            held <= 1'b1;
            if (cmd_rd || cmd_wr) begin
              state <= S_L1;
            end else if (cmd_sto) begin
              state <= S_STO_A;
            end else begin
              state    <= S_IDLE;
              tip      <= 1'b0;
              busy_cmd <= 1'b0;
              iflag    <= 1'b1;
            end
          end
          S_L1:    state <= S_L2;
          S_L2:    state <= S_H1;
          S_H1:    state <= S_H2;
          S_H2: begin
            if (bcnt == 4'd8) begin
              if (cmd_wr) rxack <= sda_i;
              if (cmd_rd) rxr   <= sh;
              if (cmd_sto) begin
                state <= S_STO_A;
              end else begin
                state    <= S_IDLE;
                tip      <= 1'b0;
                busy_cmd <= 1'b0;
                iflag    <= 1'b1;
              end
            end else begin
              bcnt  <= bcnt + 4'd1;
              state <= S_L1;
              if (cmd_wr) sh <= {sh[6:0], 1'b0};
              else        sh <= {sh[6:0], sda_i};
            end
          end
          S_STO_A: state <= S_STO_B;
          S_STO_B: state <= S_STO_C;
          S_STO_C: begin
            state    <= S_IDLE;
            held     <= 1'b0;
            tip      <= 1'b0;
            busy_cmd <= 1'b0;
            iflag    <= 1'b1;
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
