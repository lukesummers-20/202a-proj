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
    S_IDLE, S_RS0, S_RS1, S_SS, S_SL, S_BL, S_BH, S_BS, S_BF,
    S_PL, S_PH, S_PE
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [15:0] pc;
  logic        en, ien;
  logic        rxack, busy, al, tip, iflag, held;
  logic [7:0]  txr, rxr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitidx;
  logic        prev_scl, prev_sda;

  logic active, wait_hi, adv, step_end, stop_det, start_det, in_cmd;
  logic bit_val, al_evt;

  always_comb begin
    active    = (st != S_IDLE);
    wait_hi   = (st == S_RS1) || (st == S_BH) || (st == S_PH);
    adv       = active && (!wait_hi || scl_i);
    step_end  = adv && (pc == prer);
    stop_det  = scl_i && prev_scl && !prev_sda && sda_i;
    start_det = scl_i && prev_scl && prev_sda && !sda_i;
    in_cmd    = active && (st != S_PL) && (st != S_PH) && (st != S_PE);
    if (c_wr)
      bit_val = (bitidx == 4'd8) ? 1'b1 : txr[~bitidx[2:0]];
    else
      bit_val = (bitidx == 4'd8) ? c_ack : 1'b1;
    al_evt = (in_cmd && stop_det) ||
             (step_end && (st == S_BS) &&
              ((c_wr && (bitidx < 4'd8)) || (c_rd && (bitidx == 4'd8))) &&
              bit_val && !sda_i);
  end

  // Bus line outputs and interrupt, derived from the sequencer state
  always_comb begin
    case (st)
      S_IDLE:  begin scl_o = !held; sda_o = 1'b1;    end
      S_RS0:   begin scl_o = 1'b0;  sda_o = 1'b1;    end
      S_RS1:   begin scl_o = 1'b1;  sda_o = 1'b1;    end
      S_SS:    begin scl_o = 1'b1;  sda_o = 1'b0;    end
      S_SL:    begin scl_o = 1'b0;  sda_o = 1'b0;    end
      S_BL:    begin scl_o = 1'b0;  sda_o = bit_val; end
      S_BH:    begin scl_o = 1'b1;  sda_o = bit_val; end
      S_BS:    begin scl_o = 1'b1;  sda_o = bit_val; end
      S_BF:    begin scl_o = 1'b0;  sda_o = bit_val; end
      S_PL:    begin scl_o = 1'b0;  sda_o = 1'b0;    end
      S_PH:    begin scl_o = 1'b1;  sda_o = 1'b0;    end
      S_PE:    begin scl_o = 1'b1;  sda_o = 1'b1;    end
      default: begin scl_o = 1'b1;  sda_o = 1'b1;    end
    endcase
    inta_o = iflag && ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      prer     <= 16'hFFFF;
      pc       <= 16'd0;
      en       <= 1'b0;
      ien      <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      held     <= 1'b0;
      txr      <= 8'd0;
      rxr      <= 8'd0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      bitidx   <= 4'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'd0;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      // Bus-level START/STOP monitor for BUSY
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Bit-period timing counter
      if (!active || step_end || al_evt)
        pc <= 16'd0;
      else if (adv)
        pc <= pc + 16'd1;

      // Sequencer
      if (al_evt) begin
        st   <= S_IDLE;
        held <= 1'b0;
        al   <= 1'b1;
        tip  <= 1'b0;
        iflag <= 1'b1;
      end else if (step_end) begin
        case (st)
          S_RS0: st <= S_RS1;
          S_RS1: st <= S_SS;
          S_SS:  st <= S_SL;
          S_SL:  st <= (c_wr || c_rd) ? S_BL : S_PL;
          S_BL:  st <= S_BH;
          S_BH:  st <= S_BS;
          S_BS: begin
            st <= S_BF;
            if (c_wr && (bitidx == 4'd8))
              rxack <= sda_i;
            if (c_rd && (bitidx < 4'd8))
              rxr <= {rxr[6:0], sda_i};
          end
          S_BF: begin
            if (bitidx == 4'd8) begin
              if (c_sto) begin
                st <= S_PL;
              end else begin
                st    <= S_IDLE;
                held  <= 1'b1;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end else begin
              st     <= S_BL;
              bitidx <= bitidx + 4'd1;
            end
          end
          S_PL: st <= S_PH;
          S_PH: st <= S_PE;
          S_PE: begin
            st    <= S_IDLE;
            held  <= 1'b0;
            tip   <= 1'b0;
            iflag <= 1'b1;
          end
          default: st <= S_IDLE;
        endcase
      end

      // Host bus interface
      ack_o <= 1'b0;
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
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
              if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                c_sta  <= dat_i[7];
                c_sto  <= dat_i[6];
                c_rd   <= dat_i[5];
                c_wr   <= dat_i[4];
                c_ack  <= dat_i[3];
                bitidx <= 4'd0;
                tip    <= 1'b1;
                if (dat_i[7])
                  al <= 1'b0;
                if (dat_i[7])
                  st <= held ? S_RS0 : S_RS1;
                else if (dat_i[5] || dat_i[4])
                  st <= S_BL;
                else
                  st <= S_PL;
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {en, ien, 6'b000000};
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_o <= 8'd0;
          endcase
        end
      end
    end
  end

endmodule
