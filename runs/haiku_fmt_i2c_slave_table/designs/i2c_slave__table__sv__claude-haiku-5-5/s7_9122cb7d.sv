module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

  typedef enum logic [2:0] {
    S_IDLE, S_ADDR, S_RX, S_TX, S_ACK0, S_ACK1, S_ACK2
  } state_t;

  typedef enum logic [1:0] {
    AF_ADDR, AF_WDATA, AF_RMAST
  } after_t;

  state_t state;
  after_t aft;

  // ---------------- input synchronisation and glitch filter ----------------
  // A level must persist for 5 consecutive clk cycles to be accepted.
  logic scl_f, sda_f;
  logic scl_p, sda_p;
  logic [2:0] scl_cnt, sda_cnt;

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_f   <= 1'b1;
      sda_f   <= 1'b1;
      scl_p   <= 1'b1;
      sda_p   <= 1'b1;
      scl_cnt <= 3'd0;
      sda_cnt <= 3'd0;
    end else begin
      if (scl == scl_f) begin
        scl_cnt <= 3'd0;
      end else if (scl_cnt == 3'd4) begin
        scl_f   <= scl;
        scl_cnt <= 3'd0;
      end else begin
        scl_cnt <= scl_cnt + 3'd1;
      end

      if (sda_i == sda_f) begin
        sda_cnt <= 3'd0;
      end else if (sda_cnt == 3'd4) begin
        sda_f   <= sda_i;
        sda_cnt <= 3'd0;
      end else begin
        sda_cnt <= sda_cnt + 3'd1;
      end

      scl_p <= scl_f;
      sda_p <= sda_f;
    end
  end

  logic ev_sclr, ev_sclf, ev_start, ev_stop;
  assign ev_sclr  = scl_f & ~scl_p;
  assign ev_sclf  = ~scl_f & scl_p;
  assign ev_start = scl_f & ~sda_f & sda_p;
  assign ev_stop  = scl_f & sda_f & ~sda_p;

  // ---------------- protocol state ----------------
  logic [7:0] sh, txs, ptr;
  logic [2:0] bcnt;
  logic       rd_q, wr_first, ack_drv, ackin;
  logic [7:0] full;
  logic [7:0] rdval;

  assign full = {sh[6:0], sda_f};

  // Value of the register selected by the pointer
  always_comb begin
    case (ptr)
      8'd0:    rdval = reg0_o;
      8'd1:    rdval = reg1_o;
      8'd2:    rdval = reg2_o;
      8'd3:    rdval = reg3_o;
      8'd4:    rdval = reg4_i;
      8'd5:    rdval = reg5_i;
      8'd6:    rdval = reg6_i;
      8'd7:    rdval = reg7_i;
      default: rdval = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      aft      <= AF_ADDR;
      sda_o    <= 1'b1;
      ptr      <= 8'd0;
      bcnt     <= 3'd0;
      sh       <= 8'd0;
      txs      <= 8'd0;
      rd_q     <= 1'b0;
      wr_first <= 1'b0;
      ack_drv  <= 1'b1;
      ackin    <= 1'b1;
      reg0_o   <= 8'd0;
      reg1_o   <= 8'd0;
      reg2_o   <= 8'd0;
      reg3_o   <= 8'd0;
    end else if (ev_start) begin
      state <= S_ADDR;
      bcnt  <= 3'd0;
    end else if (ev_stop) begin
      state <= S_IDLE;
      sda_o <= 1'b1;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore everything until the next START
        end

        S_ADDR: begin
          if (ev_sclr) begin
            sh <= full;
            if (bcnt == 3'd7) begin
              bcnt <= 3'd0;
              if (full[7:1] == 7'h3C) begin
                rd_q     <= full[0];
                wr_first <= 1'b1;
                ack_drv  <= 1'b0;
                aft      <= AF_ADDR;
                state    <= S_ACK0;
              end else begin
                state <= S_IDLE;
              end
            end else begin
              bcnt <= bcnt + 3'd1;
            end
          end
        end

        S_RX: begin
          if (ev_sclr) begin
            sh <= full;
            if (bcnt == 3'd7) begin
              bcnt <= 3'd0;
              if (wr_first) begin
                ptr      <= full;
                wr_first <= 1'b0;
              end else begin
                case (ptr)
                  8'd0: reg0_o <= full;
                  8'd1: reg1_o <= full;
                  8'd2: reg2_o <= full;
                  8'd3: reg3_o <= full;
                  default: ;
                endcase
                ptr <= ptr + 8'd1;
              end
              ack_drv <= 1'b0;
              aft     <= AF_WDATA;
              state   <= S_ACK0;
            end else begin
              bcnt <= bcnt + 3'd1;
            end
          end
        end

        S_TX: begin
          if (ev_sclr) begin
            if (bcnt == 3'd7) begin
              bcnt    <= 3'd0;
              ack_drv <= 1'b1;
              aft     <= AF_RMAST;
              state   <= S_ACK0;
            end else begin
              bcnt <= bcnt + 3'd1;
            end
          end else if (ev_sclf) begin
            sda_o <= txs[7];
            txs   <= {txs[6:0], 1'b0};
          end
        end

        S_ACK0: begin
          if (ev_sclf) begin
            sda_o <= ack_drv;
            state <= S_ACK1;
          end
        end

        S_ACK1: begin
          if (ev_sclr) begin
            ackin <= ~sda_f;
            state <= S_ACK2;
          end
        end

        S_ACK2: begin
          if (ev_sclf) begin
            case (aft)
              AF_ADDR: begin
                if (rd_q) begin
                  sda_o <= rdval[7];
                  txs   <= {rdval[6:0], 1'b0};
                  ptr   <= ptr + 8'd1;
                  bcnt  <= 3'd0;
                  state <= S_TX;
                end else begin
                  sda_o <= 1'b1;
                  bcnt  <= 3'd0;
                  state <= S_RX;
                end
              end

              AF_WDATA: begin
                sda_o <= 1'b1;
                bcnt  <= 3'd0;
                state <= S_RX;
              end

              AF_RMAST: begin
                if (ackin) begin
                  sda_o <= rdval[7];
                  txs   <= {rdval[6:0], 1'b0};
                  ptr   <= ptr + 8'd1;
                  bcnt  <= 3'd0;
                  state <= S_TX;
                end else begin
                  sda_o <= 1'b1;
                  state <= S_IDLE;
                end
              end

              default: begin
                sda_o <= 1'b1;
                state <= S_IDLE;
              end
            endcase
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

endmodule
