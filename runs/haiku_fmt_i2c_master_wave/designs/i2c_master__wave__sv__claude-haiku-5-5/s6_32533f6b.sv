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
    S_IDLE,       // bus released (no transfer in progress, no hold)
    S_HOLD,       // clock held low, waiting for next command
    S_SDA1_SCL0,  // repeated START prep: data released, clock low
    S_SCL1,       // clock released, wait for scl_i high
    S_SDA0_SCL1,  // START: data falls while clock high
    S_SDA0_SCL0,  // clock falls after START
    S_D0,         // bit slot: clock low, drive data
    S_D1,         // bit slot: clock released, wait for scl_i high
    S_D2,         // bit slot: clock high, sample
    S_D3,         // bit slot: clock low, end of slot
    S_STO0,       // STOP: data low, clock low
    S_STO1,       // STOP: clock released, data low
    S_STO2        // STOP: data released while clock high
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic [7:0]  txr, rxr, sh;
  logic        ctr_en, ctr_ien;
  logic        if_q, al_q, tip_q, rxack_q, busy_q, prev_sda;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitc;
  logic        tick, go, data_bit, sto_state, al_event;

  always_comb begin
    tick = (cnt == prer);
  end

  always_comb begin
    data_bit  = (bitc < 4'd8) ? (c_wr ? sh[7] : 1'b1) : (c_wr ? 1'b1 : c_ack);
    sto_state = (st == S_STO0) || (st == S_STO1) || (st == S_STO2);
    al_event  = ((st == S_D2) && tick &&
                 ((c_wr && (bitc < 4'd8) && sh[7] && !sda_i) ||
                  (c_rd && (bitc == 4'd8) && c_ack && !sda_i)))
                || (tip_q && !sto_state && scl_i && !prev_sda && sda_i);
  end

  always_comb begin
    case (st)
      S_IDLE, S_HOLD: go = 1'b1;
      S_SCL1, S_D1:   go = tick & scl_i;
      default:        go = tick;
    endcase
  end

  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE:       begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD:       begin scl_o = 1'b0; sda_o = 1'b1; end
      S_SDA1_SCL0:  begin scl_o = 1'b0; sda_o = 1'b1; end
      S_SCL1:       begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SDA0_SCL1:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SDA0_SCL0:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_D0, S_D3:   begin scl_o = 1'b0; sda_o = data_bit; end
      S_D1, S_D2:   begin scl_o = 1'b1; sda_o = data_bit; end
      S_STO0:       begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO1:       begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO2:       begin scl_o = 1'b1; sda_o = 1'b1; end
      default:      begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      prer     <= 16'hFFFF;
      cnt      <= 16'd0;
      txr      <= 8'd0;
      rxr      <= 8'd0;
      sh       <= 8'd0;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      if_q     <= 1'b0;
      al_q     <= 1'b0;
      tip_q    <= 1'b0;
      rxack_q  <= 1'b0;
      busy_q   <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      bitc     <= 4'd0;
      prev_sda <= 1'b1;
      dat_o    <= 8'd0;
      ack_o    <= 1'b0;
      inta_o   <= 1'b0;
    end else begin
      prev_sda <= sda_i;
      inta_o   <= if_q & ctr_ien;
      ack_o    <= 1'b0;

      // bus activity monitor (START sets busy, STOP clears it)
      if (scl_i && prev_sda && !sda_i)
        busy_q <= 1'b1;
      else if (scl_i && !prev_sda && sda_i)
        busy_q <= 1'b0;

      // phase timer
      if (go)
        cnt <= 16'd0;
      else if (!tick)
        cnt <= cnt + 16'd1;

      // bit-level sequencer
      if (al_event) begin
        st    <= S_IDLE;
        tip_q <= 1'b0;
        al_q  <= 1'b1;
        if_q  <= 1'b1;
      end else begin
        case (st)
          S_IDLE, S_HOLD: ;
          S_SDA1_SCL0: if (go) st <= S_SCL1;
          S_SCL1:      if (go) st <= S_SDA0_SCL1;
          S_SDA0_SCL1: if (go) st <= S_SDA0_SCL0;
          S_SDA0_SCL0: if (go) st <= S_D0;
          S_D0:        if (go) st <= S_D1;
          S_D1:        if (go) st <= S_D2;
          S_D2: begin
            if (go) begin
              st <= S_D3;
              if (c_rd && (bitc < 4'd8))
                sh <= {sh[6:0], sda_i};
              if (bitc == 4'd8)
                rxack_q <= sda_i;
            end
          end
          S_D3: begin
            if (go) begin
              if (bitc == 4'd8) begin
                if (c_rd)
                  rxr <= sh;
                tip_q <= 1'b0;
                if_q  <= 1'b1;
                if (c_sto)
                  st <= S_STO0;
                else
                  st <= S_HOLD;
              end else begin
                bitc <= bitc + 4'd1;
                st   <= S_D0;
                if (c_wr)
                  sh <= {sh[6:0], 1'b0};
              end
            end
          end
          S_STO0: if (go) st <= S_STO1;
          S_STO1: if (go) st <= S_STO2;
          S_STO2: begin
            if (go) begin
              st    <= S_IDLE;
              tip_q <= 1'b0;
              if_q  <= 1'b1;
            end
          end
          default: st <= S_IDLE;
        endcase
      end

      // register bus access (takes effect exactly once)
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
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
              if (dat_i[0])
                if_q <= 1'b0;
              if (ctr_en && !tip_q && (dat_i[4] || dat_i[5] || dat_i[6])) begin
                tip_q <= 1'b1;
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                bitc  <= 4'd0;
                sh    <= txr;
                if (dat_i[7])
                  al_q <= 1'b0;
                if (dat_i[7]) begin
                  if (st == S_HOLD)
                    st <= S_SDA1_SCL0;
                  else
                    st <= S_SCL1;
                end else if (dat_i[4] || dat_i[5]) begin
                  st <= S_D0;
                end else begin
                  st <= S_STO0;
                end
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {ctr_en, ctr_ien, 6'b000000};
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack_q, busy_q, al_q, 3'b000, tip_q, if_q};
            default: dat_o <= 8'd0;
          endcase
        end
      end
    end
  end

endmodule
