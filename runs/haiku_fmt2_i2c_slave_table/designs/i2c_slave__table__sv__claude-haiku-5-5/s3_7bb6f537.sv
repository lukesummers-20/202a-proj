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

  localparam logic [6:0] DEV_ADDR = 7'h3C;
  // A level must persist for FILT_MAX+1 = 5 consecutive clk samples to be accepted
  localparam logic [2:0] FILT_MAX = 3'd4;

  typedef enum logic [3:0] {
    S_IDLE,
    S_RX,
    S_RXA_F,
    S_RXA_H,
    S_RXA_L,
    S_TX,
    S_TX_LAST,
    S_TX_REL,
    S_TX_ACKH,
    S_TX_ACKE
  } state_t;

  state_t     state;

  // synchronizers and glitch filters
  logic       scl_m1, scl_m2, sda_m1, sda_m2;
  logic       scl_f, sda_f;
  logic [2:0] scl_cnt, sda_cnt;
  logic       scl_q, sda_q;

  // event detection
  logic       s_rise, s_fall, s_start, s_stop;

  // protocol state
  logic [2:0] bitcnt;
  logic [7:0] rx_sh, tx_sh, ptr;
  logic [7:0] r0, r1, r2, r3;
  logic       rd, wr_first, expect_addr;

  logic [7:0] rx_byte;
  logic [7:0] rd_val;

  // ---------------- input synchronization and glitch filtering ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_m1  <= 1'b1;
      scl_m2  <= 1'b1;
      sda_m1  <= 1'b1;
      sda_m2  <= 1'b1;
      scl_f   <= 1'b1;
      sda_f   <= 1'b1;
      scl_cnt <= 3'd0;
      sda_cnt <= 3'd0;
    end else begin
      scl_m1 <= scl;
      scl_m2 <= scl_m1;
      sda_m1 <= sda_i;
      sda_m2 <= sda_m1;

      if (scl_m2 == scl_f) begin
        scl_cnt <= 3'd0;
      end else if (scl_cnt == FILT_MAX) begin
        scl_f   <= scl_m2;
        scl_cnt <= 3'd0;
      end else begin
        scl_cnt <= scl_cnt + 3'd1;
      end

      if (sda_m2 == sda_f) begin
        sda_cnt <= 3'd0;
      end else if (sda_cnt == FILT_MAX) begin
        sda_f   <= sda_m2;
        sda_cnt <= 3'd0;
      end else begin
        sda_cnt <= sda_cnt + 3'd1;
      end
    end
  end

  // previous filtered values for edge detection
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_q <= 1'b1;
      sda_q <= 1'b1;
    end else begin
      scl_q <= scl_f;
      sda_q <= sda_f;
    end
  end

  always_comb begin
    s_rise  = scl_f & ~scl_q;
    s_fall  = ~scl_f & scl_q;
    s_start = scl_f & sda_q & ~sda_f;
    s_stop  = scl_f & ~sda_q & sda_f;
    rx_byte = {rx_sh[6:0], sda_f};
  end

  // ---------------- register read mux ----------------
  always_comb begin
    case (ptr)
      8'd0:    rd_val = r0;
      8'd1:    rd_val = r1;
      8'd2:    rd_val = r2;
      8'd3:    rd_val = r3;
      8'd4:    rd_val = reg4_i;
      8'd5:    rd_val = reg5_i;
      8'd6:    rd_val = reg6_i;
      8'd7:    rd_val = reg7_i;
      default: rd_val = 8'h00;
    endcase
  end

  // ---------------- protocol state machine ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state       <= S_IDLE;
      sda_o       <= 1'b1;
      bitcnt      <= 3'd0;
      rx_sh       <= 8'h00;
      tx_sh       <= 8'h00;
      ptr         <= 8'h00;
      r0          <= 8'h00;
      r1          <= 8'h00;
      r2          <= 8'h00;
      r3          <= 8'h00;
      rd          <= 1'b0;
      wr_first    <= 1'b0;
      expect_addr <= 1'b1;
    end else if (s_start) begin
      state       <= S_RX;
      bitcnt      <= 3'd0;
      expect_addr <= 1'b1;
    end else if (s_stop) begin
      state <= S_IDLE;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore bus until next START
        end

        S_RX: begin
          if (s_rise) begin
            rx_sh  <= rx_byte;
            bitcnt <= bitcnt + 3'd1;
            if (bitcnt == 3'd7) begin
              // full byte received
              if (expect_addr) begin
                if (rx_byte[7:1] == DEV_ADDR) begin
                  rd          <= rx_byte[0];
                  wr_first    <= ~rx_byte[0];
                  expect_addr <= 1'b0;
                  state       <= S_RXA_F;
                end else begin
                  state <= S_IDLE;   // not acknowledged, ignore until START
                end
              end else if (!rd) begin
                // write transfer data byte
                state <= S_RXA_F;
                if (wr_first) begin
                  ptr      <= rx_byte;
                  wr_first <= 1'b0;
                end else begin
                  case (ptr)
                    8'd0:    r0 <= rx_byte;
                    8'd1:    r1 <= rx_byte;
                    8'd2:    r2 <= rx_byte;
                    8'd3:    r3 <= rx_byte;
                    default: ;
                  endcase
                  ptr <= ptr + 8'd1;
                end
              end else begin
                state <= S_IDLE;
              end
            end
          end
        end

        S_RXA_F: begin
          // drive acknowledge during low phase
          if (s_fall) begin
            sda_o <= 1'b0;
            state <= S_RXA_H;
          end
        end

        S_RXA_H: begin
          if (s_rise) state <= S_RXA_L;
        end

        S_RXA_L: begin
          if (s_fall) begin
            if (rd) begin
              // read transfer: send first bit of the register
              sda_o  <= rd_val[7];
              tx_sh  <= {rd_val[6:0], 1'b0};
              ptr    <= ptr + 8'd1;
              bitcnt <= 3'd1;
              state  <= S_TX;
            end else begin
              sda_o  <= 1'b1;
              bitcnt <= 3'd0;
              state  <= S_RX;
            end
          end
        end

        S_TX: begin
          if (s_fall) begin
            sda_o <= tx_sh[7];
            tx_sh <= {tx_sh[6:0], 1'b0};
            if (bitcnt == 3'd7) begin
              state <= S_TX_LAST;
            end else begin
              bitcnt <= bitcnt + 3'd1;
            end
          end
        end

        S_TX_LAST: begin
          if (s_rise) state <= S_TX_REL;
        end

        S_TX_REL: begin
          // release line for master acknowledge
          if (s_fall) begin
            sda_o <= 1'b1;
            state <= S_TX_ACKH;
          end
        end

        S_TX_ACKH: begin
          if (s_rise) begin
            if (sda_f) state <= S_IDLE;     // not acknowledged
            else       state <= S_TX_ACKE;  // acknowledged
          end
        end

        S_TX_ACKE: begin
          if (s_fall) begin
            sda_o  <= rd_val[7];
            tx_sh  <= {rd_val[6:0], 1'b0};
            ptr    <= ptr + 8'd1;
            bitcnt <= 3'd1;
            state  <= S_TX;
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

  assign reg0_o = r0;
  assign reg1_o = r1;
  assign reg2_o = r2;
  assign reg3_o = r3;

endmodule
