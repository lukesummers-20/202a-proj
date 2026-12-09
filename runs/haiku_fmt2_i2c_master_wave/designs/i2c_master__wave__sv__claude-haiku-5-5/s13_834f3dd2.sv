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

  typedef enum logic [2:0] {OP_IDLE, OP_HOLD, OP_START, OP_BYTE, OP_ACK, OP_STOP} op_t;

  op_t         op;
  logic [1:0]  q;
  logic [2:0]  bitn;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic [7:0]  rd_mux;
  logic        iflag, tip, al, busy, rxack, hold_sda;
  logic        cmd_byte, cmd_rd, cmd_sto, cmd_ack;
  logic        sda_d, scl_d;
  logic        scl_n, sda_n;
  logic        en;
  logic        active, tick, qend;
  logic        accept, bus_wr, cr_wr, iack_wr, cmd_go;
  logic        lost_w, lost_r, lost_s, lost;
  logic        start_seen, stop_seen, done_ev;

  assign en       = ctr[7];
  assign inta_o   = iflag & ctr[6];
  assign accept   = cyc_i & stb_i & ~ack_o;
  assign bus_wr   = accept & we_i;
  assign cr_wr    = bus_wr & (adr_i == 3'd4);
  assign iack_wr  = cr_wr & dat_i[0];
  assign cmd_go   = cr_wr & en & (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]) &
                    ((op == OP_IDLE) || (op == OP_HOLD));
  assign active   = (op != OP_IDLE) && (op != OP_HOLD);
  assign tick     = active & (~scl_n | scl_i);
  assign qend     = tick & (cnt == prer);

  assign start_seen = scl_i & scl_d & sda_d & ~sda_i;
  assign stop_seen  = scl_i & scl_d & ~sda_d & sda_i;

  // Output waveforms as a function of the current operation and quarter
  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    case (op)
      OP_IDLE: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
      OP_HOLD: begin
        scl_n = 1'b0;
        sda_n = hold_sda;
      end
      OP_START: begin
        case (q)
          2'd0: begin scl_n = 1'b0; sda_n = 1'b1; end
          2'd1: begin scl_n = 1'b1; sda_n = 1'b1; end
          2'd2: begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b0; sda_n = 1'b0; end
        endcase
      end
      OP_BYTE: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = cmd_rd ? 1'b1 : txr[bitn];
      end
      OP_ACK: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = cmd_rd ? cmd_ack : 1'b1;
      end
      OP_STOP: begin
        case (q)
          2'd0: begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd1: begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase
  end

  assign scl_o = scl_n;
  assign sda_o = sda_n;

  // Arbitration loss detection
  always_comb begin
    lost_w = (op == OP_BYTE) & ~cmd_rd & txr[bitn] & ((q == 2'd1) || (q == 2'd2)) & scl_i & ~sda_i;
    lost_r = (op == OP_ACK)  & cmd_rd & cmd_ack & ((q == 2'd1) || (q == 2'd2)) & scl_i & ~sda_i;
    lost_s = stop_seen & ((op == OP_START) || (op == OP_BYTE) || (op == OP_ACK));
    lost   = active & (lost_w | lost_r | lost_s);
  end

  // Command completion event
  always_comb begin
    done_ev = qend & ~lost &
              (((op == OP_ACK)   && (q == 2'd3) && ~cmd_sto) ||
               ((op == OP_STOP)  && (q == 2'd2)) ||
               ((op == OP_START) && (q == 2'd3) && ~cmd_byte && ~cmd_sto));
  end

  // Read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_mux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      iflag    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      hold_sda <= 1'b1;
      cmd_byte <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_ack  <= 1'b0;
      sda_d    <= 1'b1;
      scl_d    <= 1'b1;
      op       <= OP_IDLE;
      q        <= 2'd0;
      bitn     <= 3'd0;
      cnt      <= 16'd0;
    end else begin
      ack_o <= accept;
      if (accept) dat_o <= rd_mux;

      // Register writes from the bus
      if (bus_wr) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= dat_i;
          3'd3: txr        <= dat_i;
          default: ;
        endcase
      end

      sda_d <= sda_i;
      scl_d <= scl_i;
      if (start_seen)     busy <= 1'b1;
      else if (stop_seen) busy <= 1'b0;

      // Interrupt flag
      if (lost | done_ev)  iflag <= 1'b1;
      else if (iack_wr)    iflag <= 1'b0;

      // Arbitration lost flag
      if (cmd_go & dat_i[7]) al <= 1'b0;
      else if (lost)         al <= 1'b1;

      // Received acknowledge sampled during write ACK pulse
      if (active && op == OP_ACK && q == 2'd2 && !cmd_rd && tick && cnt == prer)
        rxack <= sda_i;

      if (cmd_go) begin
        cnt      <= 16'd0;
        cmd_byte <= dat_i[5] | dat_i[4];
        cmd_rd   <= dat_i[5];
        cmd_sto  <= dat_i[6];
        cmd_ack  <= dat_i[3];
        tip      <= dat_i[5] | dat_i[4];
        if (dat_i[7]) begin
          op <= OP_START;
          q  <= (op == OP_IDLE) ? 2'd1 : 2'd0;
        end else if (dat_i[5] | dat_i[4]) begin
          op   <= OP_BYTE;
          q    <= 2'd0;
          bitn <= 3'd7;
        end else begin
          op <= OP_STOP;
          q  <= 2'd0;
        end
      end else if (lost) begin
        op  <= OP_IDLE;
        q   <= 2'd0;
        cnt <= 16'd0;
        tip <= 1'b0;
      end else if (qend) begin
        cnt <= 16'd0;
        case (op)
          OP_START: begin
            if (q == 2'd3) begin
              if (cmd_byte) begin
                op   <= OP_BYTE;
                q    <= 2'd0;
                bitn <= 3'd7;
              end else if (cmd_sto) begin
                op <= OP_STOP;
                q  <= 2'd0;
              end else begin
                op       <= OP_HOLD;
                hold_sda <= 1'b1;
                tip      <= 1'b0;
              end
            end else begin
              q <= q + 2'd1;
            end
          end
          OP_BYTE: begin
            if (q == 2'd2 && cmd_rd) shreg <= {shreg[6:0], sda_i};
            if (q == 2'd3) begin
              q <= 2'd0;
              if (bitn == 3'd0) op <= OP_ACK;
              else              bitn <= bitn - 3'd1;
            end else begin
              q <= q + 2'd1;
            end
          end
          OP_ACK: begin
            if (q == 2'd3) begin
              if (cmd_rd) rxr <= shreg;
              if (cmd_sto) begin
                op <= OP_STOP;
                q  <= 2'd0;
              end else begin
                op       <= OP_HOLD;
                hold_sda <= cmd_rd ? cmd_ack : 1'b1;
                tip      <= 1'b0;
              end
            end else begin
              q <= q + 2'd1;
            end
          end
          OP_STOP: begin
            if (q == 2'd2) begin
              op  <= OP_IDLE;
              q   <= 2'd0;
              tip <= 1'b0;
            end else begin
              q <= q + 2'd1;
            end
          end
          default: ;
        endcase
      end else if (tick) begin
        cnt <= cnt + 16'd1;
      end
    end
  end

endmodule
