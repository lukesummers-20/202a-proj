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
    ST_IDLE, ST_S0, ST_S1, ST_S2, ST_S3,
    ST_B0, ST_B1, ST_B2, ST_B3,
    ST_P0, ST_P1, ST_P2, ST_DONE
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr, txr, rxr, rsh;
  logic        if_r, tip, al, busy, rxack;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  bitcnt;
  logic [15:0] cnt;
  logic        sda_q;

  logic        acc, cmd_go, hi_state, hold, adv;
  logic        bitval, chk_bit, lost_ar, lost_stop, lost;
  logic        start_det, stop_det;
  logic [7:0]  rdmux, sr;

  always_comb begin
    sr = {rxack, busy, al, 3'b000, tip, if_r};
    case (adr_i)
      3'd0:    rdmux = prer[7:0];
      3'd1:    rdmux = prer[15:8];
      3'd2:    rdmux = ctr;
      3'd3:    rdmux = rxr;
      3'd4:    rdmux = sr;
      default: rdmux = 8'h00;
    endcase

    acc     = cyc_i & stb_i & ~ack_o;
    cmd_go  = acc & we_i & (adr_i == 3'd4) & ctr[7] &
              (dat_i[4] | dat_i[5] | dat_i[6]) & (state == ST_IDLE);

    hi_state = (state == ST_S1) || (state == ST_S2) ||
               (state == ST_B1) || (state == ST_B2) ||
               (state == ST_P1) || (state == ST_P2);
    hold = hi_state & ~scl_i;
    adv  = ~hold & (cnt == prer);

    if (bitcnt == 4'd8) bitval = c_rd ? c_ack : 1'b1;
    else                bitval = c_wr ? txr[3'd7 - bitcnt[2:0]] : 1'b1;

    chk_bit   = (c_wr & (bitcnt != 4'd8) & txr[3'd7 - bitcnt[2:0]]) |
                (c_rd & (bitcnt == 4'd8) & c_ack);

    start_det = sda_q & ~sda_i & scl_i;
    stop_det  = ~sda_q & sda_i & scl_i;

    lost_ar   = ((state == ST_B1) || (state == ST_B2)) & chk_bit & ~sda_i & scl_i;
    lost_stop = stop_det & ((state == ST_B0) || (state == ST_B1) ||
                            (state == ST_B2) || (state == ST_B3));
    lost      = lost_ar | lost_stop;

    inta_o = if_r & ctr[6];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= ST_IDLE;
      prer   <= 16'hFFFF;
      ctr    <= 8'h00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      rsh    <= 8'h00;
      if_r   <= 1'b0;
      tip    <= 1'b0;
      al     <= 1'b0;
      busy   <= 1'b0;
      rxack  <= 1'b0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      bitcnt <= 4'd0;
      cnt    <= 16'd0;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
    end else begin
      sda_q <= sda_i;
      ack_o <= acc;
      if (acc) dat_o <= rdmux;

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // register bus writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= dat_i;
          3'd3: txr        <= dat_i;
          3'd4: if (dat_i[0]) if_r <= 1'b0;   // IACK
          default: ;
        endcase
      end

      // bit counter / stretch-aware phase timer
      if (lost || state == ST_IDLE || state == ST_DONE || adv || hold)
        cnt <= 16'd0;
      else
        cnt <= cnt + 16'd1;

      // command sequencer
      if (lost) begin
        state <= ST_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        tip   <= 1'b0;
        if_r  <= 1'b1;
        al    <= 1'b1;
      end else begin
        case (state)
          ST_IDLE: begin
            if (cmd_go) begin
              c_sta  <= dat_i[7];
              c_sto  <= dat_i[6];
              c_rd   <= dat_i[5];
              c_wr   <= dat_i[4];
              c_ack  <= dat_i[3];
              tip    <= dat_i[4] | dat_i[5];
              if (dat_i[7]) al <= 1'b0;
              bitcnt <= 4'd0;
              if (dat_i[7])                 state <= scl_o ? ST_S1 : ST_S0;
              else if (dat_i[4] | dat_i[5]) state <= ST_B0;
              else                          state <= ST_P0;
            end
          end

          // START sequence
          ST_S0: begin
            scl_o <= 1'b0; sda_o <= 1'b1;
            if (adv) state <= ST_S1;
          end
          ST_S1: begin
            scl_o <= 1'b1; sda_o <= 1'b1;
            if (adv) state <= ST_S2;
          end
          ST_S2: begin
            scl_o <= 1'b1; sda_o <= 1'b0;
            if (adv) state <= ST_S3;
          end
          ST_S3: begin
            scl_o <= 1'b0; sda_o <= 1'b0;
            if (adv) begin
              bitcnt <= 4'd0;
              state  <= (c_rd | c_wr) ? ST_B0 : (c_sto ? ST_P0 : ST_DONE);
            end
          end

          // byte transfer (8 data bits + ninth clock)
          ST_B0: begin
            scl_o <= 1'b0; sda_o <= bitval;
            if (adv) state <= ST_B1;
          end
          ST_B1: begin
            scl_o <= 1'b1; sda_o <= bitval;
            if (adv) state <= ST_B2;
          end
          ST_B2: begin
            scl_o <= 1'b1; sda_o <= bitval;
            if (adv) begin
              if (bitcnt != 4'd8) begin
                if (c_rd) rsh <= {rsh[6:0], sda_i};
              end else if (c_wr) begin
                rxack <= sda_i;
              end
              state <= ST_B3;
            end
          end
          ST_B3: begin
            scl_o <= 1'b0; sda_o <= bitval;
            if (adv) begin
              if (bitcnt == 4'd8) begin
                if (c_rd) rxr <= rsh;
                state <= c_sto ? ST_P0 : ST_DONE;
              end else begin
                bitcnt <= bitcnt + 4'd1;
                state  <= ST_B0;
              end
            end
          end

          // STOP sequence
          ST_P0: begin
            scl_o <= 1'b0; sda_o <= 1'b0;
            if (adv) state <= ST_P1;
          end
          ST_P1: begin
            scl_o <= 1'b1; sda_o <= 1'b0;
            if (adv) state <= ST_P2;
          end
          ST_P2: begin
            scl_o <= 1'b1; sda_o <= 1'b1;
            if (adv) state <= ST_DONE;
          end

          ST_DONE: begin
            if_r  <= 1'b1;
            tip   <= 1'b0;
            state <= ST_IDLE;
          end

          default: state <= ST_IDLE;
        endcase
      end
    end
  end

endmodule
