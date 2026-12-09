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
    S_IDLE, S_HOLD, S_SDAREL, S_SCLREL, S_SDALOW, S_SCLLOW,
    S_Q0, S_Q1, S_Q2, S_Q3, S_SPA, S_SPB, S_SPC
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, dat_q;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, al, tip, iflag, busy;
  logic [15:0] cnt;
  logic [3:0]  bitcnt;
  logic        ack_q, sda_q, scl_q;

  logic acc, qdone, stretch_st, dbit, drive_one, in_cmd;
  logic bus_start, bus_stop, lost;

  always_comb begin
    acc        = cyc_i && stb_i && !ack_q;
    stretch_st = (state == S_SCLREL) || (state == S_Q2) || (state == S_SPB);
    qdone      = (cnt == prer) && (!stretch_st || scl_i);

    // data/ack bit currently driven during a bit cycle
    if (bitcnt[3]) dbit = c_rd ? c_ack : 1'b1;
    else           dbit = c_wr ? txr[~bitcnt[2:0]] : 1'b1;

    // a 1 that this device is actively driving (arbitration relevant)
    if (bitcnt[3]) drive_one = c_rd & c_ack;
    else           drive_one = c_wr & txr[~bitcnt[2:0]];

    in_cmd = (state == S_SDAREL) || (state == S_SCLREL) || (state == S_SDALOW) ||
             (state == S_SCLLOW) || (state == S_Q0) || (state == S_Q1) ||
             (state == S_Q2) || (state == S_Q3);

    bus_start = scl_i && scl_q && sda_q && !sda_i;
    bus_stop  = scl_i && scl_q && !sda_q && sda_i;

    lost = (in_cmd && bus_stop) ||
           ((state == S_Q3) && qdone && drive_one && !sda_i);
  end

  // line drive outputs (combinational from state; 0 = pull low, 1 = release)
  always_comb begin
    case (state)
      S_IDLE:   begin scl_o = 1'b1; sda_o = 1'b1; end
      S_HOLD:   begin scl_o = 1'b0; sda_o = dbit; end
      S_SDAREL: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_SCLREL: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_SDALOW: begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SCLLOW: begin scl_o = 1'b0; sda_o = 1'b0; end
      S_Q0:     begin scl_o = 1'b0; sda_o = dbit; end
      S_Q1:     begin scl_o = 1'b0; sda_o = dbit; end
      S_Q2:     begin scl_o = 1'b1; sda_o = dbit; end
      S_Q3:     begin scl_o = 1'b1; sda_o = dbit; end
      S_SPA:    begin scl_o = 1'b0; sda_o = 1'b0; end
      S_SPB:    begin scl_o = 1'b1; sda_o = 1'b0; end
      S_SPC:    begin scl_o = 1'b1; sda_o = 1'b1; end
      default:  begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_comb begin
    inta_o = iflag & ien;
  end

  always_comb begin
    case (adr_i)
      3'd0:    dat_o = prer[7:0];
      3'd1:    dat_o = prer[15:8];
      3'd2:    dat_o = {en, ien, 6'b0};
      3'd3:    dat_o = rxr;
      3'd4:    dat_o = {rxack, busy, al, 3'b000, tip, iflag};
      default: dat_o = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= S_IDLE;
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      dat_q  <= 8'h00;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      rxack  <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      iflag  <= 1'b0;
      busy   <= 1'b0;
      cnt    <= 16'd0;
      bitcnt <= 4'd0;
      ack_q  <= 1'b0;
      sda_q  <= 1'b1;
      scl_q  <= 1'b1;
      ack_o  <= 1'b0;
    end else begin
      ack_q  <= acc;
      ack_o  <= acc;
      sda_q  <= sda_i;
      scl_q  <= scl_i;

      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // count within the current quarter-phase
      if (qdone)
        cnt <= 16'd0;
      else if (!stretch_st || scl_i)
        cnt <= cnt + 16'd1;

      // bit-level sequencer
      if (lost) begin
        state <= S_IDLE;
        tip   <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
      end else begin
        case (state)
          S_SDAREL: if (qdone) state <= S_SCLREL;
          S_SCLREL: if (qdone) state <= S_SDALOW;
          S_SDALOW: if (qdone) state <= S_SCLLOW;
          S_SCLLOW: if (qdone) begin
            if (c_wr || c_rd)
              state <= S_Q0;
            else if (c_sto)
              state <= S_SPA;
            else begin
              state <= S_HOLD;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
          end
          S_Q0: if (qdone) state <= S_Q1;
          S_Q1: if (qdone) state <= S_Q2;
          S_Q2: if (qdone) state <= S_Q3;
          S_Q3: if (qdone) begin
            if (c_rd && !bitcnt[3])
              rxr <= {rxr[6:0], sda_i};
            if (c_wr && bitcnt[3])
              rxack <= sda_i;
            if (bitcnt[3]) begin
              if (c_sto)
                state <= S_SPA;
              else begin
                state <= S_HOLD;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end else begin
              bitcnt <= bitcnt + 4'd1;
              state  <= S_Q0;
            end
          end
          S_SPA: if (qdone) state <= S_SPB;
          S_SPB: if (qdone) state <= S_SPC;
          S_SPC: if (qdone) begin
            state <= S_IDLE;
            tip   <= 1'b0;
            iflag <= 1'b1;
          end
          default: ;
        endcase
      end

      // register bus access (takes effect once per access)
      if (acc) begin
        dat_q <= dat_o;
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
              if (dat_i[0])
                iflag <= 1'b0;
              if (en && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                c_sta  <= dat_i[7];
                c_sto  <= dat_i[6];
                c_rd   <= dat_i[5];
                c_wr   <= dat_i[4];
                c_ack  <= dat_i[3];
                tip    <= dat_i[5] | dat_i[4];
                bitcnt <= 4'd0;
                cnt    <= 16'd0;
                if (dat_i[7])
                  al <= 1'b0;
                if (dat_i[7])
                  state <= (state == S_HOLD) ? S_SDAREL : S_SCLREL;
                else if (dat_i[5] | dat_i[4])
                  state <= S_Q0;
                else
                  state <= S_SPA;
              end
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
