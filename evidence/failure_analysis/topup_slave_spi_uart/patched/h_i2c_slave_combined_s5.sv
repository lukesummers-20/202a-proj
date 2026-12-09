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

  typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WRX, S_RTX} state_t;

  state_t    state;
  logic [3:0] bitcnt;
  logic [7:0] shreg;
  logic [7:0] ptr;
  logic       is_read;
  logic       first;
  logic [7:0] mem_rd;

  // input synchronizers and glitch filters
  logic scl_s1, scl_s2, sda_s1, sda_s2;
  logic scl_f, sda_f, scl_p, sda_p;
  logic [2:0] scl_cnt, sda_cnt;

  logic start_ev, stop_ev, rise_ev, fall_ev;

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s1  <= 1'b1;
      scl_s2  <= 1'b1;
      sda_s1  <= 1'b1;
      sda_s2  <= 1'b1;
      scl_f   <= 1'b1;
      sda_f   <= 1'b1;
      scl_p   <= 1'b1;
      sda_p   <= 1'b1;
      scl_cnt <= 3'd0;
      sda_cnt <= 3'd0;
    end else begin
      scl_s1 <= scl;
      scl_s2 <= scl_s1;
      sda_s1 <= sda_i;
      sda_s2 <= sda_s1;
      scl_p  <= scl_f;
      sda_p  <= sda_f;

      if (scl_s2 == scl_f) scl_cnt <= 3'd0;
      else if (scl_cnt == 3'd4) begin
        scl_f   <= scl_s2;
        scl_cnt <= 3'd0;
      end else scl_cnt <= scl_cnt + 3'd1;

      if (sda_s2 == sda_f) sda_cnt <= 3'd0;
      else if (sda_cnt == 3'd4) begin
        sda_f   <= sda_s2;
        sda_cnt <= 3'd0;
      end else sda_cnt <= sda_cnt + 3'd1;
    end
  end

  always_comb begin
    start_ev = sda_p & ~sda_f & scl_f;
    stop_ev  = ~sda_p & sda_f & scl_f;
    rise_ev  = scl_f & ~scl_p;
    fall_ev  = ~scl_f & scl_p;
  end

  // register read mux
  always_comb begin
    case (ptr)
      8'd0:    mem_rd = reg0_o;
      8'd1:    mem_rd = reg1_o;
      8'd2:    mem_rd = reg2_o;
      8'd3:    mem_rd = reg3_o;
      8'd4:    mem_rd = reg4_i;
      8'd5:    mem_rd = reg5_i;
      8'd6:    mem_rd = reg6_i;
      8'd7:    mem_rd = reg7_i;
      default: mem_rd = 8'h00;
    endcase
  end

  // protocol engine
  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      bitcnt  <= 4'd0;
      shreg   <= 8'h00;
      ptr     <= 8'h00;
      is_read <= 1'b0;
      first   <= 1'b0;
      reg0_o  <= 8'h00;
      reg1_o  <= 8'h00;
      reg2_o  <= 8'h00;
      reg3_o  <= 8'h00;
      sda_o   <= 1'b1;
    end else if (start_ev) begin
      state  <= S_ADDR;
      bitcnt <= 4'd15;
      sda_o  <= 1'b1;
    end else if (stop_ev) begin
      state <= S_IDLE;
      sda_o <= 1'b1;
    end else if (state != S_IDLE) begin
      if (rise_ev) begin
        if (bitcnt < 4'd8 && state != S_RTX)
          shreg <= {shreg[6:0], sda_f};
        case (state)
          S_ADDR: begin
            if (bitcnt == 4'd7) begin
              if (shreg[6:0] != 7'h3C) state <= S_IDLE;
              else is_read <= sda_f;
            end
          end
          S_RTX: begin
            if (bitcnt == 4'd8 && sda_f) state <= S_IDLE; // master NACK
          end
          default: ;
        endcase
      end

      if (fall_ev) begin
        if (bitcnt == 4'd15) bitcnt <= 4'd0; else if (bitcnt < 4'd7) begin
          bitcnt <= bitcnt + 4'd1;
          if (state == S_RTX) begin
            sda_o <= shreg[6];
            shreg <= {shreg[6:0], 1'b0};
          end
        end else if (bitcnt == 4'd7) begin
          bitcnt <= 4'd8;
          // ACK for address/write bytes, release after read bytes
          sda_o <= (state == S_RTX) ? 1'b1 : 1'b0;
        end else begin
          // end of acknowledge slot
          bitcnt <= 4'd0;
          sda_o  <= 1'b1;
          case (state)
            S_ADDR: begin
              if (is_read) begin
                state <= S_RTX;
                shreg <= mem_rd;
                sda_o <= mem_rd[7];
                ptr   <= ptr + 8'd1;
              end else begin
                state <= S_WRX;
                first <= 1'b1;
              end
            end
            S_WRX: begin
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
            S_RTX: begin
              // master acknowledged (NACK already handled on rising edge)
              shreg <= mem_rd;
              sda_o <= mem_rd[7];
              ptr   <= ptr + 8'd1;
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
