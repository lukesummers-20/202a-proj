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

  typedef enum logic [1:0] {O_IDLE, O_START, O_BIT, O_STOP} op_t;

  op_t        op;
  logic [15:0] prer;
  logic       en, ien;
  logic [7:0] txr, rxr;
  logic       rxack, busy, al, tip, if_;
  logic [1:0] qtr;
  logic [3:0] bitcnt;
  logic [15:0] cnt;
  logic       held;
  logic       cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic       prev_scl, prev_sda, sdar;

  logic       acc;
  logic       scl_c, sda_c, bit_val;
  logic       qgate;
  logic       lost_stop, lost_d;

  // access detection: process on the first edge at which the access is seen
  always_comb begin
    acc = cyc_i & stb_i & ~ack_o;
  end

  // combinational bus-line decode for the current sub-step
  always_comb begin
    if (bitcnt == 4'd8)
      bit_val = cmd_wr ? 1'b1 : cmd_ack;
    else if (cmd_wr)
      bit_val = txr[3'd7 - bitcnt[2:0]];
    else
      bit_val = 1'b1;
  end

  always_comb begin
    scl_c = 1'b1;
    sda_c = 1'b1;
    case (op)
      O_START: begin
        if (held) begin
          case (qtr)
            2'd0: begin scl_c = 1'b0; sda_c = 1'b1; end
            2'd1: begin scl_c = 1'b1; sda_c = 1'b1; end
            2'd2: begin scl_c = 1'b1; sda_c = 1'b0; end
            default: begin scl_c = 1'b0; sda_c = 1'b0; end
          endcase
        end else begin
          case (qtr)
            2'd0: begin scl_c = 1'b1; sda_c = 1'b1; end
            2'd1: begin scl_c = 1'b1; sda_c = 1'b0; end
            default: begin scl_c = 1'b0; sda_c = 1'b0; end
          endcase
        end
      end
      O_BIT: begin
        scl_c = (qtr == 2'd1) || (qtr == 2'd2);
        sda_c = bit_val;
      end
      O_STOP: begin
        case (qtr)
          2'd0: begin scl_c = 1'b0; sda_c = 1'b0; end
          2'd1: begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b1; sda_c = 1'b1; end
        endcase
      end
      default: begin
        scl_c = 1'b1;
        sda_c = 1'b1;
      end
    endcase
  end

  // clock-stretch gating: a high quarter only counts while scl_i is high
  always_comb begin
    qgate = scl_c ? scl_i : 1'b1;
  end

  // arbitration detection
  always_comb begin
    lost_stop = (op != O_IDLE) && (op != O_STOP) && scl_i && prev_scl && !prev_sda && sda_i;
    lost_d    = (op == O_BIT) && (qtr == 2'd2) && (cnt == 16'd0) && scl_i && sda_c && !sda_i &&
                ((cmd_wr && (bitcnt < 4'd8)) || (cmd_rd && cmd_ack && (bitcnt == 4'd8)));
  end

  // output drive
  always_comb begin
    if (op == O_IDLE) begin
      scl_o = ~held;
      sda_o = held ? sdar : 1'b1;
    end else begin
      scl_o = scl_c;
      sda_o = sda_c;
    end
  end

  // register bus read mux
  logic [7:0] rd_mux;
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'd0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_};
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
      if_      <= 1'b0;
      op       <= O_IDLE;
      qtr      <= 2'd0;
      bitcnt   <= 4'd0;
      cnt      <= 16'd0;
      held     <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      sdar     <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      inta_o   <= 1'b0;
    end else begin
      ack_o    <= acc;
      inta_o   <= if_ & ien;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      sdar     <= sda_o;

      // bus START / STOP tracking for BUSY
      if (scl_i && prev_scl) begin
        if (prev_sda && !sda_i)
          busy <= 1'b1;
        else if (!prev_sda && sda_i)
          busy <= 1'b0;
      end

      // register access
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
            3'd4: begin
              if (dat_i[0])
                if_ <= 1'b0;
              if (en && (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4])) begin
                if (dat_i[5] || dat_i[4] || dat_i[7] || dat_i[6]) begin
                  cmd_sto <= dat_i[6];
                  cmd_rd  <= dat_i[5];
                  cmd_wr  <= dat_i[4];
                  cmd_ack <= dat_i[3];
                  if (dat_i[7])
                    al <= 1'b0;
                  if (dat_i[5] || dat_i[4])
                    tip <= 1'b1;
                  cnt    <= prer;
                  qtr    <= 2'd0;
                  bitcnt <= 4'd0;
                  if (dat_i[7])
                    op <= O_START;
                  else if (dat_i[5] || dat_i[4])
                    op <= O_BIT;
                  else
                    op <= O_STOP;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // command sequencer
      if (op != O_IDLE) begin
        if (qgate) begin
          if (cnt != 16'd0) begin
            cnt <= cnt - 16'd1;
          end else begin
            cnt <= prer;
            case (op)
              O_START: begin
                if (qtr == 2'd3) begin
                  held   <= 1'b1;
                  op     <= O_BIT;
                  qtr    <= 2'd0;
                  bitcnt <= 4'd0;
                end else begin
                  qtr <= qtr + 2'd1;
                end
              end
              O_BIT: begin
                if (qtr == 2'd2) begin
                  if (cmd_rd && (bitcnt < 4'd8))
                    rxr <= {rxr[6:0], sda_i};
                  if (cmd_wr && (bitcnt == 4'd8))
                    rxack <= sda_i;
                end
                if (qtr == 2'd3) begin
                  if (bitcnt == 4'd8) begin
                    if (cmd_sto) begin
                      op  <= O_STOP;
                      qtr <= 2'd0;
                    end else begin
                      op  <= O_IDLE;
                      if_ <= 1'b1;
                      tip <= 1'b0;
                    end
                  end else begin
                    bitcnt <= bitcnt + 4'd1;
                    qtr    <= 2'd0;
                  end
                end else begin
                  qtr <= qtr + 2'd1;
                end
              end
              O_STOP: begin
                if (qtr == 2'd2) begin
                  op   <= O_IDLE;
                  held <= 1'b0;
                  if_  <= 1'b1;
                  tip  <= 1'b0;
                end else begin
                  qtr <= qtr + 2'd1;
                end
              end
              default: ;
            endcase
          end
        end
      end

      // arbitration lost: release lines, abandon command (highest priority)
      if (lost_stop || lost_d) begin
        op   <= O_IDLE;
        held <= 1'b0;
        al   <= 1'b1;
        if_  <= 1'b1;
        tip  <= 1'b0;
      end
    end
  end

endmodule
