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
    S_ADDR_ACK,
    S_WR_BYTE,
    S_WR_ACK,
    S_RD_BYTE,
    S_RD_ACK
  } state_t;

  state_t state;

  // input synchronizers and glitch filters
  logic scl_s1, scl_s2, sda_s1, sda_s2;
  logic scl_f, sda_f, scl_f_d, sda_f_d;
  logic [2:0] scl_cnt, sda_cnt;

  // event signals
  logic scl_rise, scl_fall, start_ev, stop_ev;

  // datapath
  logic [7:0] shreg, ptr;
  logic [3:0] bitcnt;
  logic       first;
  logic [7:0] rd_val;

  // ---------------- input synchronization and glitch filtering ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s1  <= 1'b1;
      scl_s2  <= 1'b1;
      sda_s1  <= 1'b1;
      sda_s2  <= 1'b1;
      scl_f   <= 1'b1;
      sda_f   <= 1'b1;
      scl_f_d <= 1'b1;
      sda_f_d <= 1'b1;
      scl_cnt <= 3'd0;
      sda_cnt <= 3'd0;
    end else begin
      scl_s1  <= scl;
      scl_s2  <= scl_s1;
      sda_s1  <= sda_i;
      sda_s2  <= sda_s1;
      scl_f_d <= scl_f;
      sda_f_d <= sda_f;

      if (scl_s2 == scl_f) begin
        scl_cnt <= 3'd0;
      end else begin
        scl_cnt <= scl_cnt + 3'd1;
        if (scl_cnt == 3'd4) scl_f <= scl_s2;
      end

      if (sda_s2 == sda_f) begin
        sda_cnt <= 3'd0;
      end else begin
        sda_cnt <= sda_cnt + 3'd1;
        if (sda_cnt == 3'd4) sda_f <= sda_s2;
      end
    end
  end

  // ---------------- edge detection ----------------
  always_comb begin
    scl_rise = scl_f & ~scl_f_d;
    scl_fall = ~scl_f & scl_f_d;
    start_ev = ~sda_f & sda_f_d & scl_f;
    stop_ev  = sda_f & ~sda_f_d & scl_f;
  end

  // ---------------- read data selection ----------------
  always_comb begin
    case (ptr)
      8'd0:    rd_val = reg0_o;
      8'd1:    rd_val = reg1_o;
      8'd2:    rd_val = reg2_o;
      8'd3:    rd_val = reg3_o;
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
      state  <= S_IDLE;
      sda_o  <= 1'b1;
      bitcnt <= 4'd0;
      shreg  <= 8'd0;
      ptr    <= 8'd0;
      first  <= 1'b0;
      reg0_o <= 8'd0;
      reg1_o <= 8'd0;
      reg2_o <= 8'd0;
      reg3_o <= 8'd0;
    end else if (start_ev) begin
      state  <= S_ADDR;
      bitcnt <= 4'd0;
      sda_o  <= 1'b1;
      first  <= 1'b0;
    end else if (stop_ev) begin
      state  <= S_IDLE;
      sda_o  <= 1'b1;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore all bus activity until the next START
        end

        S_ADDR: begin
          if (scl_rise) begin
            shreg  <= {shreg[6:0], sda_f};
            bitcnt <= bitcnt + 4'd1;
          end else if (scl_fall && bitcnt == 4'd8) begin
            if (shreg[7:1] == 7'h3C) begin
              sda_o  <= 1'b0;
              state  <= S_ADDR_ACK;
              bitcnt <= 4'd0;
              first  <= 1'b1;
            end else begin
              sda_o  <= 1'b1;
              state  <= S_IDLE;
            end
          end
        end

        S_ADDR_ACK: begin
          if (scl_fall) begin
            if (shreg[0]) begin
              // read transfer: send selected register
              sda_o  <= rd_val[7];
              shreg  <= {rd_val[6:0], 1'b0};
              bitcnt <= 4'd1;
              state  <= S_RD_BYTE;
            end else begin
              // write transfer: receive next byte
              sda_o  <= 1'b1;
              bitcnt <= 4'd0;
              state  <= S_WR_BYTE;
            end
          end
        end

        S_WR_BYTE: begin
          if (scl_rise) begin
            shreg  <= {shreg[6:0], sda_f};
            bitcnt <= bitcnt + 4'd1;
          end else if (scl_fall && bitcnt == 4'd8) begin
            sda_o  <= 1'b0;
            state  <= S_WR_ACK;
            bitcnt <= 4'd0;
            if (first) begin
              ptr   <= shreg;
              first <= 1'b0;
            end else begin
              if (ptr[7:2] == 6'd0) begin
                case (ptr[1:0])
                  2'd0: reg0_o <= shreg;
                  2'd1: reg1_o <= shreg;
                  2'd2: reg2_o <= shreg;
                  default: reg3_o <= shreg;
                endcase
              end
              ptr <= ptr + 8'd1;
            end
          end
        end

        S_WR_ACK: begin
          if (scl_fall) begin
            sda_o <= 1'b1;
            state <= S_WR_BYTE;
          end
        end

        S_RD_BYTE: begin
          if (scl_fall) begin
            if (bitcnt == 4'd8) begin
              // last bit sent: release line for master's acknowledge
              sda_o  <= 1'b1;
              state  <= S_RD_ACK;
              bitcnt <= 4'd0;
              ptr    <= ptr + 8'd1;
            end else begin
              sda_o  <= shreg[7];
              shreg  <= {shreg[6:0], 1'b0};
              bitcnt <= bitcnt + 4'd1;
            end
          end
        end

        S_RD_ACK: begin
          if (scl_rise) begin
            if (sda_f) begin
              // master did not acknowledge: stop sending
              state <= S_IDLE;
            end
          end else if (scl_fall) begin
            // master acknowledged: send next byte
            sda_o  <= rd_val[7];
            shreg  <= {rd_val[6:0], 1'b0};
            bitcnt <= 4'd1;
            state  <= S_RD_BYTE;
          end
        end

        default: begin
          state <= S_IDLE;
          sda_o <= 1'b1;
        end
      endcase
    end
  end

endmodule
