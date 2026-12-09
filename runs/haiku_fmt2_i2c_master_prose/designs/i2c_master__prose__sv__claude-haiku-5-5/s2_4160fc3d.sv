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

  typedef enum logic [1:0] {OP_NONE, OP_START, OP_BYTE, OP_STOP} op_t;

  op_t         op;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        rxack, busy, al, tip, iflag;
  logic        own;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [1:0]  q;
  logic [15:0] cnt;
  logic [3:0]  bitn;
  logic        hold_scl, hold_sda;
  logic        scl_prev, sda_prev;
  logic        scl_d, sda_d;
  logic        bit_val;
  logic [7:0]  rd_mux;

  logic access, cmd_acc, cnt_end, cnt_hold;
  logic start_det, stop_det, al_bit, arb_now;

  assign access    = cyc_i & stb_i & ~ack_o;
  assign start_det = scl_i & scl_prev & sda_prev & ~sda_i;
  assign stop_det  = scl_i & scl_prev & ~sda_prev & sda_i;
  assign cnt_hold  = (q == 2'd1) & ~scl_i;
  assign cnt_end   = ~cnt_hold & (cnt == prer);
  assign cmd_acc   = access & we_i & (adr_i == 3'd4) & en & (op == OP_NONE)
                   & (dat_i[6] | dat_i[5] | dat_i[4]);

  assign al_bit   = bit_val & ~sda_i & ((bitn < 4'd8) ? c_wr : c_rd);
  assign arb_now  = ((op == OP_START) || (op == OP_BYTE)) & stop_det
                  | (cnt_end & (op == OP_BYTE) & (q == 2'd2) & al_bit);

  assign inta_o = iflag & ien;

  // data bit / acknowledge value driven during BYTE operation
  always_comb begin
    if (bitn < 4'd8) bit_val = c_wr ? txr[~bitn[2:0]] : 1'b1;
    else             bit_val = c_rd ? c_ack : 1'b1;
  end

  // line drive for the current quarter
  always_comb begin
    case (op)
      OP_START: begin
        scl_d = (q != 2'd0);
        sda_d = (q == 2'd0) | (q == 2'd1);
      end
      OP_BYTE: begin
        scl_d = (q == 2'd1) | (q == 2'd2);
        sda_d = bit_val;
      end
      OP_STOP: begin
        scl_d = (q != 2'd0);
        sda_d = (q == 2'd2);
      end
      default: begin
        scl_d = hold_scl;
        sda_d = hold_sda;
      end
    endcase
  end

  always_comb begin
    scl_o = scl_d;
    sda_o = sda_d;
  end

  // register read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_mux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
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
      own      <= 1'b0;
      op       <= OP_NONE;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      q        <= 2'd0;
      cnt      <= 16'd0;
      bitn     <= 4'd0;
      hold_scl <= 1'b1;
      hold_sda <= 1'b1;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= access;
      scl_prev <= scl_i;
      sda_prev <= sda_i;
      hold_scl <= scl_d;
      hold_sda <= sda_d;

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // host register access
      if (access) begin
        dat_o <= rd_mux;
        if (we_i) begin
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
      end

      // command acceptance and bus engine
      if (cmd_acc) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        cnt  <= 16'd0;
        bitn <= 4'd0;
        if (dat_i[7]) begin
          op <= OP_START;
          q  <= own ? 2'd0 : 2'd1;
        end else if (dat_i[5] | dat_i[4]) begin
          op <= OP_BYTE;
          q  <= 2'd0;
        end else begin
          op <= OP_STOP;
          q  <= 2'd0;
        end
      end else if (op != OP_NONE) begin
        if (arb_now) begin
          al       <= 1'b1;
          iflag    <= 1'b1;
          tip      <= 1'b0;
          own      <= 1'b0;
          op       <= OP_NONE;
          hold_scl <= 1'b1;
          hold_sda <= 1'b1;
        end else if (cnt_hold) begin
          // slave is stretching the clock: hold the count
        end else if (!cnt_end) begin
          cnt <= cnt + 16'd1;
        end else begin
          cnt <= 16'd0;
          case (op)
            OP_START: begin
              if (q == 2'd0) begin
                q <= 2'd1;
              end else if (q == 2'd1) begin
                q <= 2'd2;
              end else begin
                own <= 1'b1;
                if (c_rd | c_wr) begin
                  op   <= OP_BYTE;
                  q    <= 2'd0;
                  bitn <= 4'd0;
                end else if (c_sto) begin
                  op <= OP_STOP;
                  q  <= 2'd0;
                end else begin
                  op    <= OP_NONE;
                  iflag <= 1'b1;
                  tip   <= 1'b0;
                end
              end
            end

            OP_BYTE: begin
              if (q == 2'd0) begin
                q <= 2'd1;
              end else if (q == 2'd1) begin
                q <= 2'd2;
              end else if (q == 2'd2) begin
                if (bitn == 4'd8 && c_wr) rxack <= sda_i;
                if (bitn < 4'd8 && c_rd)  rxr   <= {rxr[6:0], sda_i};
                q <= 2'd3;
              end else begin
                if (bitn == 4'd8) begin
                  if (c_sto) begin
                    op <= OP_STOP;
                    q  <= 2'd0;
                  end else begin
                    op    <= OP_NONE;
                    iflag <= 1'b1;
                    tip   <= 1'b0;
                  end
                end else begin
                  bitn <= bitn + 4'd1;
                  q    <= 2'd0;
                end
              end
            end

            OP_STOP: begin
              if (q == 2'd0) begin
                q <= 2'd1;
              end else if (q == 2'd1) begin
                q <= 2'd2;
              end else begin
                op    <= OP_NONE;
                own   <= 1'b0;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end

            default: ;
          endcase
        end
      end
    end
  end

endmodule
