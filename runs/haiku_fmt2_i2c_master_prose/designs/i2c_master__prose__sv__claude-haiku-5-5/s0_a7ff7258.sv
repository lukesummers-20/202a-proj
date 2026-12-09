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
    OP_IDLE  = 3'd0,
    OP_START = 3'd1,
    OP_WBIT  = 3'd2,
    OP_WACK  = 3'd3,
    OP_RBIT  = 3'd4,
    OP_RACK  = 3'd5,
    OP_STOP  = 3'd6
  } op_t;

  op_t         op;
  logic [1:0]  ph;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic [2:0]  bitc;
  logic        cmd_wr, cmd_rd, cmd_sto, ackbit;
  logic        rxack, busy, al, tip, iflag;
  logic        hold_scl, hold_sda;
  logic        sda_prev, scl_prev;
  logic        scl_d, sda_d;
  logic [7:0]  rd_mux;
  logic        acc, cmd_go, adv, start_seen, stop_seen, stop_hit, al_hit, fin_now;

  assign acc       = cyc_i && stb_i && !ack_o;
  assign cmd_go    = acc && we_i && (adr_i == 3'd4) && en && (op == OP_IDLE) &&
                     (dat_i[6] | dat_i[5] | dat_i[4]);
  assign adv       = (cnt == prer) && ((ph != 2'd1) || scl_i);
  assign start_seen = scl_i && scl_prev && !sda_i && sda_prev;
  assign stop_seen  = scl_i && scl_prev && sda_i && !sda_prev;
  assign stop_hit   = (op != OP_IDLE) && (op != OP_STOP) && stop_seen;
  assign al_hit     = ((op == OP_WBIT) || (op == OP_RACK)) && (ph == 2'd2) && sda_d && !sda_i;
  assign fin_now    = ((op == OP_START) && !cmd_wr && !cmd_rd && !cmd_sto) ||
                      (((op == OP_WACK) || (op == OP_RACK)) && !cmd_sto) ||
                      (op == OP_STOP);

  // Line drive, combinational from the sequencer state
  always_comb begin
    scl_d = hold_scl;
    sda_d = hold_sda;
    case (op)
      OP_START: begin
        scl_d = (ph == 2'd1) || (ph == 2'd2);
        sda_d = (ph == 2'd0) || (ph == 2'd1);
      end
      OP_STOP: begin
        scl_d = (ph != 2'd0);
        sda_d = (ph == 2'd2) || (ph == 2'd3);
      end
      OP_WBIT: begin
        scl_d = (ph == 2'd1) || (ph == 2'd2);
        sda_d = txr[bitc];
      end
      OP_WACK: begin
        scl_d = (ph == 2'd1) || (ph == 2'd2);
        sda_d = 1'b1;
      end
      OP_RBIT: begin
        scl_d = (ph == 2'd1) || (ph == 2'd2);
        sda_d = 1'b1;
      end
      OP_RACK: begin
        scl_d = (ph == 2'd1) || (ph == 2'd2);
        sda_d = ackbit;
      end
      default: ;
    endcase
  end

  assign scl_o  = scl_d;
  assign sda_o  = sda_d;
  assign inta_o = iflag && ien;

  // Register read multiplexer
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
      cmd_wr   <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_sto  <= 1'b0;
      ackbit   <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      op       <= OP_IDLE;
      ph       <= 2'd0;
      cnt      <= 16'd0;
      bitc     <= 3'd0;
      hold_scl <= 1'b1;
      hold_sda <= 1'b1;
      sda_prev <= 1'b1;
      scl_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      sda_prev <= sda_i;
      scl_prev <= scl_i;
      hold_scl <= scl_d;
      hold_sda <= sda_d;

      if (start_seen)
        busy <= 1'b1;
      else if (stop_seen)
        busy <= 1'b0;

      // Bus register access
      if (acc) begin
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

      // Bit engine / command sequencer
      if (op == OP_IDLE) begin
        if (cmd_go) begin
          cmd_wr  <= dat_i[4];
          cmd_rd  <= dat_i[5];
          cmd_sto <= dat_i[6];
          ackbit  <= dat_i[3];
          tip     <= 1'b1;
          ph      <= 2'd0;
          cnt     <= 16'd0;
          bitc    <= 3'd7;
          if (dat_i[7]) begin
            op <= OP_START;
            al <= 1'b0;
          end
          else if (dat_i[4]) op <= OP_WBIT;
          else if (dat_i[5]) op <= OP_RBIT;
          else               op <= OP_STOP;
        end
      end
      else if (al_hit || stop_hit) begin
        op       <= OP_IDLE;
        hold_scl <= 1'b1;
        hold_sda <= 1'b1;
        tip      <= 1'b0;
        al       <= 1'b1;
        iflag    <= 1'b1;
      end
      else begin
        if (adv) begin
          ph  <= ph + 2'd1;
          cnt <= 16'd0;

          if (ph == 2'd2) begin
            if (op == OP_RBIT) rxr <= {rxr[6:0], sda_i};
            if (op == OP_WACK) rxack <= sda_i;
          end

          if (ph == 2'd3) begin
            if (fin_now) begin
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
            case (op)
              OP_START: begin
                if (cmd_wr) begin
                  op   <= OP_WBIT;
                  bitc <= 3'd7;
                end
                else if (cmd_rd) begin
                  op   <= OP_RBIT;
                  bitc <= 3'd7;
                end
                else if (cmd_sto) op <= OP_STOP;
                else              op <= OP_IDLE;
              end
              OP_WBIT: begin
                if (bitc != 3'd0) bitc <= bitc - 3'd1;
                else              op   <= OP_WACK;
              end
              OP_WACK: begin
                if (cmd_sto) op <= OP_STOP;
                else         op <= OP_IDLE;
              end
              OP_RBIT: begin
                if (bitc != 3'd0) bitc <= bitc - 3'd1;
                else              op   <= OP_RACK;
              end
              OP_RACK: begin
                if (cmd_sto) op <= OP_STOP;
                else         op <= OP_IDLE;
              end
              OP_STOP: op <= OP_IDLE;
              default: ;
            endcase
          end
        end
        else if ((ph == 2'd1) && !scl_i) begin
          cnt <= 16'd0;
        end
        else begin
          cnt <= cnt + 16'd1;
        end
      end
    end
  end

endmodule
