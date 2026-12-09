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
    S_IDLE, // no command in progress
    S_RS0,  // repeated start: release data while clock low
    S_SA,   // release clock, wait until clock is seen high
    S_SA2,  // both lines high, hold one prescale period
    S_SB,   // data falls while clock high
    S_SC,   // clock falls, data low
    S_BL,   // clock low, set data bit
    S_BL2,  // clock low, data bit held
    S_BH,   // clock released, wait for clock high on bus
    S_BS,   // clock high, sample
    S_OA,   // STOP: clock low, data low
    S_OB,   // STOP: release clock, wait for clock high
    S_OC,   // STOP: clock high, data low, hold
    S_OD    // STOP: data released while clock high
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        sta_r, sto_r, rd_r, wr_r, ack_r;
  logic        pend, tip, al, busy, rxack, if_flag_q, hold;
  logic [15:0] cnt;
  logic [3:0]  nbit;
  logic        scl_q, sda_q;

  logic        acc, tick, stop_det, start_det, al_bus, is_o, bitval;
  logic [7:0]  sr_w;

  assign acc        = cyc_i & stb_i & ~ack_o;
  assign tick       = (cnt == prer);
  assign stop_det   = scl_i & scl_q & sda_i & ~sda_q;
  assign start_det  = scl_i & scl_q & ~sda_i & sda_q;
  assign is_o       = (st == S_OA) | (st == S_OB) | (st == S_OC) | (st == S_OD);
  assign al_bus     = stop_det & (st != S_IDLE) & ~is_o;
  assign sr_w       = {rxack, busy, al, 3'b000, tip, if_flag_q};
  assign bitval     = nbit[3] ? (rd_r ? ack_r : 1'b1) : (rd_r ? 1'b1 : txr[~nbit[2:0]]);

  always_comb begin
    case (st)
      S_IDLE:        begin scl_o = ~hold; sda_o = 1'b1;   end
      S_RS0:         begin scl_o = 1'b0;  sda_o = 1'b1;   end
      S_SA, S_SA2:   begin scl_o = 1'b1;  sda_o = 1'b1;   end
      S_SB:          begin scl_o = 1'b1;  sda_o = 1'b0;   end
      S_SC:          begin scl_o = 1'b0;  sda_o = 1'b0;   end
      S_BL, S_BL2:   begin scl_o = 1'b0;  sda_o = bitval; end
      S_BH, S_BS:    begin scl_o = 1'b1;  sda_o = bitval; end
      S_OA:          begin scl_o = 1'b0;  sda_o = 1'b0;   end
      S_OB, S_OC:    begin scl_o = 1'b1;  sda_o = 1'b0;   end
      S_OD:          begin scl_o = 1'b1;  sda_o = 1'b1;   end
      default:       begin scl_o = 1'b1;  sda_o = 1'b1;   end
    endcase
  end

  always_comb begin
    inta_o = if_flag_q & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer  <= 16'hFFFF;
      en    <= 1'b0;
      ien   <= 1'b0;
      txr   <= 8'h00;
      rxr   <= 8'h00;
      sta_r <= 1'b0;
      sto_r <= 1'b0;
      rd_r  <= 1'b0;
      wr_r  <= 1'b0;
      ack_r <= 1'b0;
      pend  <= 1'b0;
      tip   <= 1'b0;
      al    <= 1'b0;
      busy  <= 1'b0;
      rxack <= 1'b0;
      if_flag_q   <= 1'b0;
      hold  <= 1'b0;
      cnt   <= 16'd0;
      nbit  <= 4'd0;
      st    <= S_IDLE;
      scl_q <= 1'b1;
      sda_q <= 1'b1;
      ack_o <= 1'b0;
      dat_o <= 8'h00;
    end else begin
      ack_o <= acc;
      scl_q <= scl_i;
      sda_q <= sda_i;

      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // register read
      if (acc) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b0};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= sr_w;
          default: dat_o <= 8'h00;
        endcase
      end

      // register write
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
              if_flag_q <= 1'b0;
            if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
              sta_r <= dat_i[7];
              sto_r <= dat_i[6];
              rd_r  <= dat_i[5];
              wr_r  <= dat_i[4];
              ack_r <= dat_i[3];
              pend  <= 1'b1;
              if (dat_i[5] || dat_i[4])
                tip <= 1'b1;
              if (dat_i[7])
                al <= 1'b0;
            end
          end
          default: ;
        endcase
      end

      // command sequencer
      if (al_bus) begin
        st   <= S_IDLE;
        cnt  <= 16'd0;
        hold <= 1'b0;
        tip  <= 1'b0;
        al   <= 1'b1;
        if_flag_q  <= 1'b1;
        pend <= 1'b0;
      end else begin
        cnt <= tick ? 16'd0 : cnt + 16'd1;
        case (st)
          S_IDLE: begin
            if (pend) begin
              pend <= 1'b0;
              cnt  <= 16'd0;
              nbit <= 4'd0;
              if (sta_r)
                st <= hold ? S_RS0 : S_SA;
              else if (rd_r || wr_r)
                st <= S_BL;
              else
                st <= S_OA;
            end
          end

          S_RS0: if (tick) begin st <= S_SA;  cnt <= 16'd0; end

          S_SA:  if (tick && scl_i) begin st <= S_SA2; cnt <= 16'd0; end

          S_SA2: if (tick) begin st <= S_SB; cnt <= 16'd0; end

          S_SB:  if (tick) begin st <= S_SC; cnt <= 16'd0; end

          S_SC:  if (tick) begin st <= S_BL; cnt <= 16'd0; nbit <= 4'd0; end

          S_BL:  if (tick) begin st <= S_BL2; cnt <= 16'd0; end

          S_BL2: if (tick) begin st <= S_BH;  cnt <= 16'd0; end

          S_BH:  if (tick && scl_i) begin st <= S_BS; cnt <= 16'd0; end

          S_BS: begin
            if (tick) begin
              if ((rd_r ? (nbit == 4'd8) : (nbit < 4'd8)) && bitval && !sda_i) begin
                // arbitration lost
                st   <= S_IDLE;
                hold <= 1'b0;
                tip  <= 1'b0;
                al   <= 1'b1;
                if_flag_q  <= 1'b1;
                cnt  <= 16'd0;
              end else begin
                if (rd_r && (nbit < 4'd8))
                  rxr <= {rxr[6:0], sda_i};
                if (!rd_r && (nbit == 4'd8))
                  rxack <= sda_i;
                cnt <= 16'd0;
                if (nbit == 4'd8) begin
                  if (sto_r) begin
                    st <= S_OA;
                  end else begin
                    st   <= S_IDLE;
                    hold <= 1'b1;
                    tip  <= 1'b0;
                    if_flag_q  <= 1'b1;
                  end
                end else begin
                  nbit <= nbit + 4'd1;
                  st   <= S_BL;
                end
              end
            end
          end

          S_OA: if (tick) begin st <= S_OB; cnt <= 16'd0; end

          S_OB: if (tick && scl_i) begin st <= S_OC; cnt <= 16'd0; end

          S_OC: if (tick) begin st <= S_OD; cnt <= 16'd0; end

          S_OD: begin
            if (tick) begin
              st   <= S_IDLE;
              cnt  <= 16'd0;
              hold <= 1'b0;
              tip  <= 1'b0;
              if_flag_q  <= 1'b1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
