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
    S_IDLE, S_HOLD, S_RS0, S_SA, S_SB, S_SC,
    S_QL, S_QH, S_QS, S_QF, S_PO, S_PH, S_PE
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [15:0] pcnt;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        is_rd, is_wr, is_sto, is_ack;
  logic        rxack, busy, al, tip, iflag;
  logic [3:0]  bitcnt;
  logic        scl_d, sda_d;

  logic        acc;
  logic        tick;
  logic        start_det;
  logic        stop_det;
  logic        drive_one;
  logic        bus_active;
  logic        arb_lost;
  logic [7:0]  rdata;

  assign acc = cyc_i & stb_i & ~ack_o;

  always_comb begin
    tick       = (pcnt == 16'd0);
    start_det  = scl_i & scl_d & ~sda_i & sda_d;
    stop_det   = scl_i & scl_d & sda_i & ~sda_d;
    drive_one  = bitcnt[3] ? (is_rd & is_ack) : (is_wr & txr[3'd7 - bitcnt[2:0]]);
    bus_active = (state != S_IDLE) && (state != S_HOLD) &&
                 (state != S_PO) && (state != S_PH) && (state != S_PE);
    arb_lost   = (bus_active && stop_det) ||
                 ((state == S_QS) && tick && drive_one && ~sda_i);
  end

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rdata = prer[7:0];
      3'd1:    rdata = prer[15:8];
      3'd2:    rdata = {en, ien, 6'b0};
      3'd3:    rdata = rxr;
      3'd4:    rdata = {rxack, busy, al, 3'b000, tip, iflag};
      default: rdata = 8'h00;
    endcase
  end

  // Bus line drive (combinational from state, registered state)
  always_comb begin
    case (state)
      S_SB, S_SC, S_HOLD, S_PO, S_PH:
        sda_o = 1'b0;
      S_QL, S_QH, S_QS, S_QF:
        sda_o = bitcnt[3] ? (is_rd ? is_ack : 1'b1)
                          : (is_wr ? txr[3'd7 - bitcnt[2:0]] : 1'b1);
      default:
        sda_o = 1'b1;
    endcase
  end

  always_comb begin
    case (state)
      S_HOLD, S_RS0, S_SC, S_QL, S_QF, S_PO:
        scl_o = 1'b0;
      default:
        scl_o = 1'b1;
    endcase
  end

  always_comb begin
    inta_o = iflag & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= S_IDLE;
      prer   <= 16'hFFFF;
      pcnt   <= 16'd0;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      is_rd  <= 1'b0;
      is_wr  <= 1'b0;
      is_sto <= 1'b0;
      is_ack <= 1'b0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      iflag  <= 1'b0;
      bitcnt <= 4'd0;
      scl_d  <= 1'b1;
      sda_d  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      ack_o <= acc;
      scl_d <= scl_i;
      sda_d <= sda_i;
      pcnt  <= (tick || state == S_IDLE || state == S_HOLD || ((state == S_SA || state == S_QH || state == S_PH) && !scl_i)) ? prer : pcnt - 16'd1;

      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      if (acc)
        dat_o <= rdata;

      // Register writes (other than command acceptance)
      if (acc && we_i) begin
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

      // Command engine
      if (arb_lost) begin
        state <= S_IDLE;
        al    <= 1'b1;
        iflag <= 1'b1;
        tip   <= 1'b0;
      end else begin
        case (state)
          S_IDLE: ;
          S_HOLD: begin
            if (stop_det) state <= S_IDLE;
          end
          S_RS0: if (tick) state <= S_SA;
          S_SA:  if (tick && scl_i) state <= S_SB;
          S_SB:  if (tick) state <= S_SC;
          S_SC:  if (tick) state <= S_QL;
          S_QL:  if (tick) state <= S_QH;
          S_QH:  if (tick && scl_i) state <= S_QS;
          S_QS: begin
            if (tick) begin
              state <= S_QF;
              if (!bitcnt[3] && is_rd)
                rxr <= {rxr[6:0], sda_i};
              if (bitcnt[3] && is_wr)
                rxack <= sda_i;
            end
          end
          S_QF: begin
            if (tick) begin
              if (bitcnt[3]) begin
                if (is_sto) begin
                  state <= S_PO;
                end else begin
                  state <= S_HOLD;
                  iflag <= 1'b1;
                  tip   <= 1'b0;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
                state  <= S_QL;
              end
            end
          end
          S_PO: if (tick) state <= S_PH;
          S_PH: if (tick && scl_i) state <= S_PE;
          S_PE: begin
            if (tick) begin
              state <= S_IDLE;
              iflag <= 1'b1;
              tip   <= 1'b0;
            end
          end
          default: state <= S_IDLE;
        endcase
      end

      // Command acceptance (only in IDLE or HOLD)
      if (acc && we_i && (adr_i == 3'd4) && en && (dat_i[6] | dat_i[5] | dat_i[4])) begin
        is_rd  <= dat_i[5];
        is_wr  <= dat_i[4];
        is_sto <= dat_i[6];
        is_ack <= dat_i[3];
        bitcnt <= 4'd0;
        tip    <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[5] | dat_i[4]) begin
          if (state == S_IDLE)
            state <= S_SA;
          else if (dat_i[7])
            state <= S_RS0;
          else
            state <= S_QL;
        end else begin
          state <= S_PO;
        end
      end
    end
  end

endmodule
