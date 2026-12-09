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
    S_START = 3'd1,
    S_STOP  = 3'd2,
    S_WBIT  = 3'd3,
    S_WACK  = 3'd4,
    S_RBIT  = 3'd5,
    S_ACK   = 3'd6
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        ctr_en;
  logic        ctr_ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        al, iflag, rxack, busy, bus_held;
  logic [1:0]  q;
  logic [2:0]  bitcnt;
  logic [15:0] cnt;
  logic        sda_prev, scl_prev;
  logic        tip;
  logic        accept, cr_wr, cmd_go;
  logic        scl_c, sda_c, hold, adv, stop_det, start_det, lost;
  logic [7:0]  sr_val, rd_val;

  assign accept    = cyc_i & stb_i & ~ack_o;
  assign cr_wr     = accept & we_i & (adr_i == 3'd4);
  assign cmd_go    = cr_wr & ctr_en & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign tip       = (state != S_IDLE);
  assign stop_det  = scl_i & scl_prev & ~sda_prev & sda_i;
  assign start_det = scl_i & scl_prev & sda_prev & ~sda_i;
  assign hold      = tip & scl_c & ~scl_i;
  assign adv       = tip & ~hold & (cnt == prer);
  assign lost      = (adv & (q == 2'd3) & ((state == S_WBIT) | (state == S_ACK)) & sda_c & ~sda_i)
                   | (tip & (state != S_STOP) & stop_det);

  assign scl_o  = scl_c;
  assign sda_o  = sda_c;
  assign inta_o = iflag & ctr_ien;

  // Bus output values for the current state (combinational from registers)
  always_comb begin
    scl_c = 1'b1;
    sda_c = 1'b1;
    case (state)
      S_IDLE: begin
        scl_c = ~bus_held;
        sda_c = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b1; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b1; end
          2'd2:    begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b0; sda_c = 1'b0; end
        endcase
      end
      S_STOP: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b0; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b1; sda_c = 1'b1; end
        endcase
      end
      S_WBIT: begin
        scl_c = q[1];
        sda_c = txr[bitcnt];
      end
      S_WACK, S_RBIT: begin
        scl_c = q[1];
        sda_c = 1'b1;
      end
      S_ACK: begin
        scl_c = q[1];
        sda_c = c_ack;
      end
      default: begin
        scl_c = 1'b1;
        sda_c = 1'b1;
      end
    endcase
  end

  // Register read mux
  always_comb begin
    sr_val = {rxack, busy, al, 3'b000, tip, iflag};
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {ctr_en, ctr_ien, 6'b000000};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = sr_val;
      default: rd_val = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state     <= S_IDLE;
      prer      <= 16'hFFFF;
      ctr_en    <= 1'b0;
      ctr_ien   <= 1'b0;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      c_sta     <= 1'b0;
      c_sto     <= 1'b0;
      c_rd      <= 1'b0;
      c_wr      <= 1'b0;
      c_ack     <= 1'b0;
      al        <= 1'b0;
      iflag     <= 1'b0;
      rxack     <= 1'b0;
      busy      <= 1'b0;
      bus_held  <= 1'b0;
      q         <= 2'd0;
      bitcnt    <= 3'd7;
      cnt       <= 16'd0;
      sda_prev  <= 1'b1;
      scl_prev  <= 1'b1;
      ack_o     <= 1'b0;
      dat_o     <= 8'h00;
    end else begin
      ack_o    <= accept;
      sda_prev <= sda_i;
      scl_prev <= scl_i;

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // Register access
      if (accept) dat_o <= rd_val;

      if (accept & we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            ctr_en  <= dat_i[7];
            ctr_ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) iflag <= 1'b0;
            if (cmd_go) begin
              state  <= dat_i[7] ? S_START :
                        (dat_i[4] ? S_WBIT :
                        (dat_i[5] ? S_RBIT : S_STOP));
              q      <= 2'd0;
              bitcnt <= 3'd7;
              c_sta  <= dat_i[7];
              c_sto  <= dat_i[6];
              c_rd   <= dat_i[5];
              c_wr   <= dat_i[4];
              c_ack  <= dat_i[3];
              if (dat_i[7]) al <= 1'b0;
            end
          end
          default: ;
        endcase
      end

      // Command execution engine
      if (lost) begin
        state    <= S_IDLE;
        q        <= 2'd0;
        cnt      <= 16'd0;
        al       <= 1'b1;
        iflag    <= 1'b1;
        bus_held <= 1'b0;
      end else if (!tip) begin
        cnt <= 16'd0;
      end else if (hold) begin
        cnt <= 16'd0;
      end else if (cnt == prer) begin
        cnt <= 16'd0;
        case (state)
          S_START: begin
            if (q == 2'd3) begin
              q      <= 2'd0;
              bitcnt <= 3'd7;
              if (c_wr)      state <= S_WBIT;
              else if (c_rd) state <= S_RBIT;
              else           state <= S_STOP;
            end else begin
              q <= q + 2'd1;
            end
          end
          S_STOP: begin
            if (q == 2'd2) begin
              state    <= S_IDLE;
              q        <= 2'd0;
              iflag    <= 1'b1;
              bus_held <= 1'b0;
            end else begin
              q <= q + 2'd1;
            end
          end
          S_WBIT: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (bitcnt == 3'd0) state  <= S_WACK;
              else                bitcnt <= bitcnt - 3'd1;
            end else begin
              q <= q + 2'd1;
            end
          end
          S_RBIT: begin
            if (q == 2'd3) begin
              q   <= 2'd0;
              rxr <= {rxr[6:0], sda_i};
              if (bitcnt == 3'd0) state  <= S_ACK;
              else                bitcnt <= bitcnt - 3'd1;
            end else begin
              q <= q + 2'd1;
            end
          end
          S_WACK: begin
            if (q == 2'd3) begin
              q     <= 2'd0;
              rxack <= sda_i;
              if (c_sto) begin
                state <= S_STOP;
              end else begin
                state    <= S_IDLE;
                iflag    <= 1'b1;
                bus_held <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end
          S_ACK: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (c_sto) begin
                state <= S_STOP;
              end else begin
                state    <= S_IDLE;
                iflag    <= 1'b1;
                bus_held <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end
          default: begin
            state <= S_IDLE;
            q     <= 2'd0;
          end
        endcase
      end else begin
        cnt <= cnt + 16'd1;
      end
    end
  end

endmodule
