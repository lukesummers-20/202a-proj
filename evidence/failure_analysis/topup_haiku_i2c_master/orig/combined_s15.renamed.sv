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
    S_IDLE = 4'd0,
    S_HOLD = 4'd1,
    S_RSTA = 4'd2,
    S_SHI  = 4'd3,
    S_STAB = 4'd4,
    S_BLO1 = 4'd5,
    S_BLO2 = 4'd6,
    S_BHI  = 4'd7,
    S_BHI2 = 4'd8,
    S_SPRE = 4'd9,
    S_SPA  = 4'd10,
    S_SPB  = 4'd11,
    S_SPC  = 4'd12
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en_r, ien_r;
  logic [7:0]  txr, rxr, txsh;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        tip, al, if_flag_q, rxack, busy;
  logic        sda_r;
  logic [15:0] cnt;
  logic [3:0]  bitcnt;
  logic        scl_q, sda_q;

  logic acc, wr_cr, cmd_go, iack_wr, tdone, bitval, send_one, in_stop;
  logic stop_rise, start_fall, bhi_arb, al_ev;

  always_comb begin
    acc        = cyc_i & stb_i & ~ack_o;
    wr_cr      = acc & we_i & (adr_i == 3'd4);
    cmd_go     = wr_cr & en_r & (dat_i[6] | dat_i[5] | dat_i[4]);
    iack_wr    = wr_cr & dat_i[0];
    tdone      = (cnt == prer);
    bitval     = (bitcnt == 4'd8) ? (c_rd ? c_ack : 1'b1) : (c_wr ? txsh[7] : 1'b1);
    send_one   = sda_r & ((c_wr & (bitcnt != 4'd8)) | (c_rd & (bitcnt == 4'd8)));
    in_stop    = (state == S_SPRE) | (state == S_SPA) | (state == S_SPB) | (state == S_SPC);
    stop_rise  = scl_i & scl_q & sda_i & ~sda_q;
    start_fall = scl_i & scl_q & ~sda_i & sda_q;
    bhi_arb    = (state == S_BHI) & scl_i & send_one & ~sda_i;
    al_ev      = tip & ~in_stop & (stop_rise | bhi_arb);
    scl_o      = (state == S_IDLE) | (state == S_SHI) | (state == S_STAB) |
                 (state == S_BHI)  | (state == S_BHI2) | (state == S_SPB) |
                 (state == S_SPC);
    sda_o      = sda_r;
    inta_o     = if_flag_q & ien_r;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= S_IDLE;
      prer   <= 16'hFFFF;
      en_r   <= 1'b0;
      ien_r  <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      txsh   <= 8'h00;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      tip    <= 1'b0;
      al     <= 1'b0;
      if_flag_q    <= 1'b0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      sda_r  <= 1'b1;
      cnt    <= 16'd0;
      bitcnt <= 4'd0;
      scl_q  <= 1'b1;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
      ack_o <= acc;

      // register bus reads
      if (acc && !we_i) begin
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en_r, ien_r, 6'b000000};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, if_flag_q};
          default: dat_o <= 8'h00;
        endcase
      end

      // register bus writes (CR handled in command logic)
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en_r  <= dat_i[7];
            ien_r <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          default: ;
        endcase
      end

      if (iack_wr) if_flag_q <= 1'b0;

      // bus status tracking
      if (stop_rise) busy <= 1'b0;
      else if (start_fall) busy <= 1'b1;

      if (cmd_go) begin
        tip   <= 1'b1;
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        txsh  <= txr;
        bitcnt <= 4'd0;
        cnt   <= 16'd0;
        if (dat_i[7]) begin
          al    <= 1'b0;
          sda_r <= 1'b1;
          state <= (state == S_HOLD) ? S_RSTA : S_SHI;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_BLO1;
        end else begin
          state <= S_SPRE;
        end
      end else begin
        case (state)
          S_IDLE: ;
          S_HOLD: ;
          S_RSTA: begin
            if (tdone) begin
              state <= S_SHI;
              cnt   <= 16'd0;
            end else cnt <= cnt + 16'd1;
          end
          S_SHI: begin
            if (scl_i) begin
              if (tdone) begin
                state <= S_STAB;
                sda_r <= 1'b0;
                cnt   <= 16'd0;
              end else cnt <= cnt + 16'd1;
            end
          end
          S_STAB: begin
            if (tdone) begin
              cnt   <= 16'd0;
              state <= (c_wr | c_rd) ? S_BLO1 : S_SPRE;
            end else cnt <= cnt + 16'd1;
          end
          S_BLO1: begin
            if (tdone) begin
              cnt   <= 16'd0;
              state <= S_BLO2;
              sda_r <= bitval;
            end else cnt <= cnt + 16'd1;
          end
          S_BLO2: begin
            if (tdone) begin
              cnt   <= 16'd0;
              state <= S_BHI;
            end else cnt <= cnt + 16'd1;
          end
          S_BHI: begin
            if (scl_i) begin
              if (tdone) begin
                cnt   <= 16'd0;
                state <= S_BHI2;
                if (c_rd && (bitcnt != 4'd8)) rxr <= {rxr[6:0], sda_i};
                if (c_wr && (bitcnt == 4'd8)) rxack <= sda_i;
              end else cnt <= cnt + 16'd1;
            end
          end
          S_BHI2: begin
            if (tdone) begin
              cnt <= 16'd0;
              if (bitcnt == 4'd8) begin
                if (c_sto) begin
                  state <= S_SPRE;
                end else begin
                  state <= S_HOLD;
                  tip   <= 1'b0;
                  if_flag_q   <= 1'b1;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
                txsh   <= {txsh[6:0], 1'b0};
                state  <= S_BLO1;
              end
            end else cnt <= cnt + 16'd1;
          end
          S_SPRE: begin
            if (tdone) begin
              cnt   <= 16'd0;
              state <= S_SPA;
              sda_r <= 1'b0;
            end else cnt <= cnt + 16'd1;
          end
          S_SPA: begin
            if (tdone) begin
              cnt   <= 16'd0;
              state <= S_SPB;
            end else cnt <= cnt + 16'd1;
          end
          S_SPB: begin
            if (scl_i) begin
              if (tdone) begin
                cnt   <= 16'd0;
                state <= S_SPC;
                sda_r <= 1'b1;
              end else cnt <= cnt + 16'd1;
            end
          end
          S_SPC: begin
            if (tdone) begin
              cnt   <= 16'd0;
              state <= S_IDLE;
              tip   <= 1'b0;
              if_flag_q   <= 1'b1;
            end else cnt <= cnt + 16'd1;
          end
          default: state <= S_IDLE;
        endcase
      end

      // arbitration lost: release both lines, abandon command
      if (al_ev) begin
        state <= S_IDLE;
        sda_r <= 1'b1;
        tip   <= 1'b0;
        al    <= 1'b1;
        if_flag_q   <= 1'b1;
        cnt   <= 16'd0;
      end
    end
  end

endmodule
