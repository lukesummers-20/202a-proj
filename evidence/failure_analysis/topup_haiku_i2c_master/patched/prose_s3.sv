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

  typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_ACK, S_STOP} state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        tip, al, if_r, busy, rxack, owned;
  logic [15:0] qcnt;
  logic [1:0]  q;
  logic [2:0]  bitcnt;
  logic        sda_q, prev_scl, prev_sda;
  logic [7:0]  rd_val;
  logic        en, ien, acc, cr_wr, hold, tick;
  logic        start_det, stop_det, al_ev, stop_ev;

  assign en    = ctr[7];
  assign ien   = ctr[6];
  assign acc   = cyc_i & stb_i & ~ack_o;
  assign cr_wr = acc & we_i & (adr_i == 3'd4);
  assign hold  = scl_o & ~scl_i;
  assign tick  = (state != S_IDLE) & ~hold & (qcnt == prer);

  assign start_det = prev_scl & scl_i & prev_sda & ~sda_i;
  assign stop_det  = prev_scl & scl_i & ~prev_sda & sda_i;

  assign al_ev  = tick & (q == 2'd2) & sda_o & ~sda_i &
                  (((state == S_BIT) & ~cmd_rd) | ((state == S_ACK) & cmd_rd));
  assign stop_ev = stop_det & ((state == S_START) | (state == S_BIT) | (state == S_ACK));

  assign inta_o = if_r & ien;

  // Bus output generation
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE: begin
        scl_o = ~owned;
        sda_o = owned ? sda_q : 1'b1;
      end
      S_START: begin
        scl_o = (q == 2'd0) ? ~owned : ((q == 2'd3) ? 1'b0 : 1'b1);
        sda_o = ~q[1];
      end
      S_BIT: begin
        scl_o = q[1];
        sda_o = cmd_rd ? 1'b1 : txr[~bitcnt];
      end
      S_ACK: begin
        scl_o = q[1];
        sda_o = cmd_rd ? cmd_ack : 1'b1;
      end
      S_STOP: begin
        scl_o = q[1];
        sda_o = (q == 2'd3);
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = ctr;
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, if_r};
      default: rd_val = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      dat_o    <= 8'h00;
      ack_o    <= 1'b0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      if_r     <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      owned    <= 1'b0;
      qcnt     <= 16'd0;
      q        <= 2'd0;
      bitcnt   <= 3'd0;
      sda_q    <= 1'b1;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      sda_q    <= sda_o;

      // bus busy tracking
      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // quarter-phase timer
      if (state == S_IDLE || tick) qcnt <= 16'd0;
      else if (!hold)              qcnt <= qcnt + 16'd1;

      // quarter index
      if (state == S_IDLE) q <= 2'd0;
      else if (tick)       q <= q + 2'd1;

      // bus register access
      if (acc) dat_o <= rd_val;
      if (acc & we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          default: ;
        endcase
      end

      // command register write
      if (cr_wr) begin
        if (dat_i[0]) if_r <= 1'b0;
        if (en && (dat_i[5] | dat_i[4] | dat_i[6])) begin
          cmd_sta <= dat_i[7];
          cmd_sto <= dat_i[6];
          cmd_rd  <= dat_i[5];
          cmd_wr  <= dat_i[4];
          cmd_ack <= dat_i[3];
          tip     <= 1'b1;
          bitcnt  <= 3'd0;
          if (dat_i[7]) al <= 1'b0;
          if (dat_i[7])               state <= S_START;
          else if (dat_i[5] | dat_i[4]) state <= S_BIT;
          else                        state <= S_STOP;
        end
      end

      // command sequencing, arbitration loss
      if (state != S_IDLE) begin
        if (al_ev || stop_ev) begin
          al    <= 1'b1;
          if_r  <= 1'b1;
          tip   <= 1'b0;
          owned <= 1'b0;
          state <= S_IDLE;
        end else if (tick) begin
          case (state)
            S_START: begin
              if (q == 2'd3) begin
                owned <= 1'b1;
                if (cmd_wr | cmd_rd) begin
                  state  <= S_BIT;
                  bitcnt <= 3'd0;
                end else if (cmd_sto) begin
                  state <= S_STOP;
                end else begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  if_r  <= 1'b1;
                end
              end
            end
            S_BIT: begin
              if (q == 2'd2 && cmd_rd) rxr[~bitcnt] <= sda_i;
              if (q == 2'd3) begin
                if (bitcnt == 3'd7) state <= S_ACK;
                else                bitcnt <= bitcnt + 3'd1;
              end
            end
            S_ACK: begin
              if (q == 2'd2 && cmd_wr) rxack <= sda_i;
              if (q == 2'd3) begin
                if (cmd_sto) begin
                  state <= S_STOP;
                end else begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  if_r  <= 1'b1;
                end
              end
            end
            S_STOP: begin
              if (q == 2'd3) begin
                state <= S_IDLE;
                owned <= 1'b0;
                tip   <= 1'b0;
                if_r  <= 1'b1;
              end
            end
            default: state <= S_IDLE;
          endcase
        end
      end
    end
  end

endmodule
