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
    S_IDLE,
    S_ADDR,
    S_ACK1,
    S_ACK2,
    S_RX,
    S_TX,
    S_TXACK,
    S_TXLOAD
  } state_t;

  state_t state;

  // Synchronizers and glitch filters
  logic scl_s1, scl_s2, scl_f, scl_q;
  logic sda_s1, sda_s2, sda_f, sda_q;
  logic [2:0] scl_cnt, sda_cnt;

  // Event signals
  logic scl_rise, scl_fall, start_ev, stop_ev;

  // Datapath
  logic [7:0] shreg;
  logic [7:0] txsh;
  logic [3:0] bitcnt;
  logic [7:0] ptr;
  logic       rw_q;
  logic       first;
  logic [7:0] rd_byte;
  logic [7:0] rxbyte;

  always_comb begin
    case (ptr)
      8'd0:    rd_byte = reg0_o;
      8'd1:    rd_byte = reg1_o;
      8'd2:    rd_byte = reg2_o;
      8'd3:    rd_byte = reg3_o;
      8'd4:    rd_byte = reg4_i;
      8'd5:    rd_byte = reg5_i;
      8'd6:    rd_byte = reg6_i;
      8'd7:    rd_byte = reg7_i;
      default: rd_byte = 8'h00;
    endcase
  end

  // Input synchronization and glitch filtering (5 consecutive equal samples accepted)
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s1  <= 1'b1;
      scl_s2  <= 1'b1;
      scl_f   <= 1'b1;
      scl_q   <= 1'b1;
      scl_cnt <= 3'd0;
      sda_s1  <= 1'b1;
      sda_s2  <= 1'b1;
      sda_f   <= 1'b1;
      sda_q   <= 1'b1;
      sda_cnt <= 3'd0;
    end else begin
      scl_s1 <= scl;
      scl_s2 <= scl_s1;
      scl_q  <= scl_f;
      sda_s1 <= sda_i;
      sda_s2 <= sda_s1;
      sda_q  <= sda_f;

      if (scl_s2 == scl_f) begin
        scl_cnt <= 3'd0;
      end else if (scl_cnt == 3'd4) begin
        scl_f   <= scl_s2;
        scl_cnt <= 3'd0;
      end else begin
        scl_cnt <= scl_cnt + 3'd1;
      end

      if (sda_s2 == sda_f) begin
        sda_cnt <= 3'd0;
      end else if (sda_cnt == 3'd4) begin
        sda_f   <= sda_s2;
        sda_cnt <= 3'd0;
      end else begin
        sda_cnt <= sda_cnt + 3'd1;
      end
    end
  end

  always_comb begin
    scl_rise = scl_f & ~scl_q;
    scl_fall = ~scl_f & scl_q;
    start_ev = scl_f & sda_q & ~sda_f;
    stop_ev  = scl_f & ~sda_q & sda_f;
  end

  // Protocol state machine and registers
  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= S_IDLE;
      sda_o  <= 1'b1;
      reg0_o <= 8'h00;
      reg1_o <= 8'h00;
      reg2_o <= 8'h00;
      reg3_o <= 8'h00;
      ptr    <= 8'h00;
      bitcnt <= 4'd0;
      shreg  <= 8'h00;
      txsh   <= 8'h00;
      rw_q   <= 1'b0;
      first  <= 1'b0;
    end else if (start_ev) begin
      state  <= S_ADDR;
      bitcnt <= 4'd0;
      sda_o  <= 1'b1;
    end else if (stop_ev) begin
      state <= S_IDLE;
      sda_o <= 1'b1;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore everything until next START
        end

        S_ADDR: begin
          if (scl_rise) begin
            if (bitcnt != 4'd7) begin
              shreg  <= {shreg[6:0], sda_f};
              bitcnt <= bitcnt + 4'd1;
            end else begin
              // 8th bit: shreg[6:0] holds address bits 7..1
              if (shreg[6:0] == 7'h3C) begin
                rw_q  <= sda_f;
                first <= 1'b1;
                state <= S_ACK1;
              end else begin
                state <= S_IDLE;
              end
            end
          end
        end

        S_ACK1: begin
          if (scl_fall) begin
            sda_o <= 1'b0;   // acknowledge
            state <= S_ACK2;
          end
        end

        S_ACK2: begin
          if (scl_fall) begin
            bitcnt <= 4'd0;
            if (rw_q) begin
              sda_o <= rd_byte[7];
              txsh  <= {rd_byte[6:0], 1'b0};
              state <= S_TX;
            end else begin
              sda_o <= 1'b1;
              state <= S_RX;
            end
          end
        end

        S_RX: begin
          if (scl_rise) begin
            if (bitcnt != 4'd7) begin
              shreg  <= {shreg[6:0], sda_f};
              bitcnt <= bitcnt + 4'd1;
            end else begin
              rxbyte = {shreg[6:0], sda_f};
              if (first) begin
                ptr   <= rxbyte;
                first <= 1'b0;
              end else begin
                case (ptr)
                  8'd0: reg0_o <= rxbyte;
                  8'd1: reg1_o <= rxbyte;
                  8'd2: reg2_o <= rxbyte;
                  8'd3: reg3_o <= rxbyte;
                  default: ;
                endcase
                ptr <= ptr + 8'd1;
              end
              state <= S_ACK1;
            end
          end
        end

        S_TX: begin
          if (scl_rise) begin
            if (bitcnt != 4'd8)
              bitcnt <= bitcnt + 4'd1;
          end else if (scl_fall) begin
            if (bitcnt == 4'd8) begin
              sda_o <= 1'b1;     // release for master acknowledge
              state <= S_TXACK;
            end else begin
              sda_o <= txsh[7];
              txsh  <= {txsh[6:0], 1'b0};
            end
          end
        end

        S_TXACK: begin
          if (scl_rise) begin
            ptr <= ptr + 8'd1;
            if (sda_f)
              state <= S_IDLE;   // no ACK from master: stop sending
            else
              state <= S_TXLOAD;
          end
        end

        S_TXLOAD: begin
          if (scl_fall) begin
            sda_o  <= rd_byte[7];
            txsh   <= {rd_byte[6:0], 1'b0};
            bitcnt <= 4'd0;
            state  <= S_TX;
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

endmodule
