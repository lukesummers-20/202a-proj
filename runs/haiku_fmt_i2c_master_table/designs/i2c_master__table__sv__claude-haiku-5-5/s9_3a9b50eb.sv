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
    OP_IDLE   = 4'd0,
    OP_HOLD   = 4'd1,
    OP_START  = 4'd2,
    OP_RSTART = 4'd3,
    OP_WBIT   = 4'd4,
    OP_RBIT   = 4'd5,
    OP_WACK   = 4'd6,
    OP_RACK   = 4'd7,
    OP_STOP   = 4'd8
  } op_t;

  op_t         op;
  logic [1:0]  q;
  logic [2:0]  bitcnt;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic        en;
  logic        ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  rxsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, iflag;
  logic        prev_scl, prev_sda;

  // combinational helpers
  logic [7:0]  rd_val;
  logic        acc, active, tick, stall, start_det, stop_det, al_ev;
  logic        scl_n, sda_n;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_o;
    active   = (op != OP_IDLE) && (op != OP_HOLD);
    tick     = active && (cnt == prer);
    stall    = (op != OP_START) && (q == 2'd1) && ~scl_i;
    start_det = scl_i & prev_scl & prev_sda & ~sda_i;
    stop_det  = scl_i & prev_scl & ~prev_sda & sda_i;

    // line levels produced by the current micro-state
    case (op)
      OP_IDLE: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
      OP_HOLD: begin
        scl_n = 1'b0;
        sda_n = 1'b1;
      end
      OP_START: begin
        scl_n = 1'b1;
        sda_n = (q == 2'd0);
      end
      OP_RSTART: begin
        scl_n = (q != 2'd0);
        sda_n = (q < 2'd2);
      end
      OP_WBIT: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = txr[3'd7 - bitcnt];
      end
      OP_RBIT, OP_WACK: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = 1'b1;
      end
      OP_RACK: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = c_ack;
      end
      OP_STOP: begin
        scl_n = (q != 2'd0);
        sda_n = (q == 2'd3);
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase

    // arbitration lost: stop condition from another master, or a released
    // data line (data bit or own not-acknowledge) sampled low while clock high
    al_ev = active && ( ((op != OP_STOP) && stop_det) ||
                        (tick && (q == 2'd2) && ((op == OP_WBIT) || (op == OP_RACK)) && sda_n && ~sda_i) );

    // register read mux
    case (adr_i)
      3'd0: rd_val = prer[7:0];
      3'd1: rd_val = prer[15:8];
      3'd2: rd_val = {en, ien, 6'd0};
      3'd3: rd_val = rxr;
      3'd4: rd_val = {rxack, busy, al, 3'd0, tip, iflag};
      default: rd_val = 8'd0;
    endcase

    scl_o  = scl_n;
    sda_o  = sda_n;
    inta_o = iflag & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'd0;
      rxr     <= 8'd0;
      rxsh    <= 8'd0;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      iflag   <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      op      <= OP_IDLE;
      q       <= 2'd0;
      bitcnt  <= 3'd0;
      cnt     <= 16'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;
      if (acc) dat_o <= rd_val;

      if (start_det) busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      if (!active || (cnt == prer)) cnt <= 16'd0;
      else cnt <= cnt + 16'd1;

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
          3'd4: if (dat_i[0]) iflag <= 1'b0;   // IACK
          default: ;
        endcase
      end

      // command accept (RD, WR or STO with EN = 1, no command in progress)
      if (acc && we_i && (adr_i == 3'd4) && en && !active &&
          (dat_i[6] | dat_i[5] | dat_i[4])) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        tip    <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        bitcnt <= 3'd0;
        q      <= 2'd0;
        if (dat_i[7])
          op <= (op == OP_HOLD) ? OP_RSTART : OP_START;
        else if (dat_i[5] | dat_i[4])
          op <= dat_i[5] ? OP_RBIT : OP_WBIT;
        else
          op <= OP_STOP;
      end

      // command engine
      if (al_ev) begin
        op    <= OP_IDLE;
        al    <= 1'b1;
        tip   <= 1'b0;
        iflag <= 1'b1;
      end else if (tick && !stall) begin
        if (q == 2'd2) begin
          if (op == OP_RBIT) rxsh <= {rxsh[6:0], sda_i};
          if (op == OP_WACK) rxack <= sda_i;
        end

        if (q != 2'd3) begin
          q <= q + 2'd1;
        end else begin
          q <= 2'd0;
          case (op)
            OP_START, OP_RSTART: begin
              bitcnt <= 3'd0;
              if (c_rd)      op <= OP_RBIT;
              else if (c_wr) op <= OP_WBIT;
              else           op <= OP_STOP;
            end
            OP_WBIT, OP_RBIT: begin
              if (bitcnt == 3'd7)
                op <= (op == OP_WBIT) ? OP_WACK : OP_RACK;
              else
                bitcnt <= bitcnt + 3'd1;
            end
            OP_WACK, OP_RACK: begin
              if (op == OP_RACK) rxr <= rxsh;
              if (c_sto) begin
                op <= OP_STOP;
              end else begin
                op    <= OP_HOLD;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end
            OP_STOP: begin
              op    <= OP_IDLE;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
