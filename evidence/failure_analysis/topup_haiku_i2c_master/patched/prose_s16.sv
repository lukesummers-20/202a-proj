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

  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_HOLD  = 3'd1,
    S_START = 3'd2,
    S_BIT   = 3'd3,
    S_ACK   = 3'd4,
    S_STOP  = 3'd5
  } state_t;

  state_t      state;
  logic [1:0]  ph;
  logic [15:0] cnt;
  logic [2:0]  bcnt;
  logic [7:0]  sh;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        rxack, busy, al, tip, iflag;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        sda_prev;
  logic        acc, done, active, tick, ph3end;
  logic        start_det, stop_det, al_ev, cmd_acc;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign done      = (cnt == prer);
  assign active    = (state == S_START) | (state == S_BIT) | (state == S_ACK) | (state == S_STOP);
  assign tick      = active & done & ((ph != 2'd2) | scl_i);
  assign ph3end    = tick & (ph == 2'd3);
  assign start_det = sda_prev & ~sda_i & scl_i;
  assign stop_det  = ~sda_prev & sda_i & scl_i;

  assign al_ev = ((state == S_BIT) & ph3end & c_wr & sh[7] & ~sda_i) |
                 ((state == S_ACK) & ph3end & c_rd & c_ack & ~sda_i) |
                 ((active & (state != S_STOP)) & stop_det);

  assign cmd_acc = acc & we_i & (adr_i == 3'd4) & ~active & en &
                   (dat_i[6] | dat_i[5] | dat_i[4]);

  // Line drivers: decoded from state and phase (phase 0,1 = clock low; 2,3 = clock high)
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_HOLD: begin
        scl_o = 1'b0;
        sda_o = 1'b1;
      end
      S_START: begin
        scl_o = ph[1];
        sda_o = (ph != 2'd3);
      end
      S_BIT: begin
        scl_o = ph[1];
        sda_o = c_wr ? sh[7] : 1'b1;
      end
      S_ACK: begin
        scl_o = ph[1];
        sda_o = c_wr ? 1'b1 : c_ack;
      end
      S_STOP: begin
        scl_o = ph[1];
        sda_o = (ph == 2'd3);
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  always_comb begin
    inta_o = iflag & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      state    <= S_IDLE;
      ph       <= 2'd0;
      cnt      <= 16'd0;
      bcnt     <= 3'd0;
      sh       <= 8'h00;
      sda_prev <= 1'b1;
    end else begin
      ack_o    <= acc;
      sda_prev <= sda_i;

      // phase timer
      if (!active || tick || (ph == 2'd2 && !scl_i)) cnt <= 16'd0;
      else if (!done)      cnt <= cnt + 16'd1;

      if (tick) ph <= ph + 2'd1;

      // bus-level busy tracking
      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // register writes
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

      // command engine
      if (al_ev) begin
        state <= S_IDLE;
        al    <= 1'b1;
        iflag <= 1'b1;
        tip   <= 1'b0;
      end else if (cmd_acc) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        sh    <= txr;
        bcnt  <= 3'd0;
        if (dat_i[7]) begin
          al    <= 1'b0;
          state <= S_START;
          ph    <= (state == S_HOLD) ? 2'd0 : 2'd2;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_BIT;
          ph    <= 2'd0;
        end else begin
          state <= S_STOP;
          ph    <= 2'd0;
        end
        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
      end else if (ph3end) begin
        case (state)
          S_START: begin
            state <= S_BIT;
          end
          S_BIT: begin
            sh   <= {sh[6:0], sda_i};
            bcnt <= bcnt + 3'd1;
            if (bcnt == 3'd7) state <= S_ACK;
          end
          S_ACK: begin
            if (c_wr) rxack <= sda_i;
            if (c_rd) rxr   <= sh;
            if (c_sto) begin
              state <= S_STOP;
            end else begin
              state <= S_HOLD;
              iflag <= 1'b1;
              tip   <= 1'b0;
            end
          end
          S_STOP: begin
            state <= S_IDLE;
            iflag <= 1'b1;
            tip   <= 1'b0;
          end
          default: ;
        endcase
      end

      // register reads
      if (acc) begin
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en, ien, 6'd0};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'd0, tip, iflag};
          default: dat_o <= 8'h00;
        endcase
      end
    end
  end

endmodule
