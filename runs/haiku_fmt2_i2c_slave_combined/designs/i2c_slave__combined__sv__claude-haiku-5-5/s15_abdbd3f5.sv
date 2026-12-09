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
    S_IDLE    = 3'd0,
    S_RX      = 3'd1,
    S_ACK_DRV = 3'd2,
    S_ACK_REL = 3'd3,
    S_TX      = 3'd4,
    S_TX_ACK  = 3'd5
  } state_t;

  state_t state;

  // input synchronizers and glitch filters (level must hold 5 clk cycles)
  logic       scl_ss, sda_ss;
  logic [4:0] scl_sh, sda_sh;
  logic       scl_f, sda_f, scl_p, sda_p;
  logic       scl_rise, scl_fall, start_ev, stop_ev;

  logic [3:0] cnt;
  logic [7:0] shreg, txsh, ptr, byte_in, rval;
  logic       addr_ph, ptr_pend, rd, ack_flag, m_ack;

  always_ff @(posedge clk) begin
    scl_ss <= scl;
    sda_ss <= sda_i;
    scl_sh <= {scl_sh[3:0], scl_ss};
    sda_sh <= {sda_sh[3:0], sda_ss};
    if (&scl_sh)       scl_f <= 1'b1;
    else if (~|scl_sh) scl_f <= 1'b0;
    if (&sda_sh)       sda_f <= 1'b1;
    else if (~|sda_sh) sda_f <= 1'b0;
    scl_p <= scl_f;
    sda_p <= sda_f;
  end

  assign scl_rise = scl_f & ~scl_p;
  assign scl_fall = ~scl_f & scl_p;
  assign start_ev = scl_f & ~sda_f & sda_p;
  assign stop_ev  = scl_f & sda_f & ~sda_p;

  always_comb begin
    byte_in = {shreg[6:0], sda_f};
    case (ptr)
      8'd0:    rval = reg0_o;
      8'd1:    rval = reg1_o;
      8'd2:    rval = reg2_o;
      8'd3:    rval = reg3_o;
      8'd4:    rval = reg4_i;
      8'd5:    rval = reg5_i;
      8'd6:    rval = reg6_i;
      8'd7:    rval = reg7_i;
      default: rval = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      sda_o    <= 1'b1;
      ptr      <= 8'd0;
      reg0_o   <= 8'd0;
      reg1_o   <= 8'd0;
      reg2_o   <= 8'd0;
      reg3_o   <= 8'd0;
      cnt      <= 4'd0;
      shreg    <= 8'd0;
      txsh     <= 8'd0;
      addr_ph  <= 1'b0;
      ptr_pend <= 1'b0;
      rd       <= 1'b0;
      ack_flag <= 1'b0;
      m_ack    <= 1'b0;
    end else if (start_ev) begin
      state   <= S_RX;
      cnt     <= 4'd0;
      addr_ph <= 1'b1;
      sda_o   <= 1'b1;
    end else if (stop_ev) begin
      state <= S_IDLE;
      sda_o <= 1'b1;
    end else if (scl_rise) begin
      case (state)
        S_RX: begin
          shreg <= byte_in;
          if (cnt == 4'd7) begin
            cnt   <= 4'd0;
            state <= S_ACK_DRV;
            if (addr_ph) begin
              addr_ph  <= 1'b0;
              ack_flag <= (byte_in[7:1] == 7'h3C);
              rd       <= byte_in[0];
              ptr_pend <= ~byte_in[0];
            end else begin
              ack_flag <= 1'b1;
              ptr_pend <= 1'b0;
              if (ptr_pend) begin
                ptr <= byte_in;
              end else begin
                ptr <= ptr + 8'd1;
                if (ptr[7:2] == 6'd0) begin
                  case (ptr[1:0])
                    2'd0: reg0_o <= byte_in;
                    2'd1: reg1_o <= byte_in;
                    2'd2: reg2_o <= byte_in;
                    default: reg3_o <= byte_in;
                  endcase
                end
              end
            end
          end else begin
            cnt <= cnt + 4'd1;
          end
        end
        S_TX: begin
          cnt <= cnt + 4'd1;
        end
        S_TX_ACK: begin
          m_ack <= ~sda_f;
        end
        default: ;
      endcase
    end else if (scl_fall) begin
      case (state)
        S_ACK_DRV: begin
          sda_o <= ~ack_flag;
          state <= ack_flag ? S_ACK_REL : S_IDLE;
        end
        S_ACK_REL: begin
          if (rd) begin
            sda_o <= rval[7];
            txsh  <= {rval[6:0], 1'b0};
            cnt   <= 4'd0;
            ptr   <= ptr + 8'd1;
            state <= S_TX;
          end else begin
            sda_o <= 1'b1;
            cnt   <= 4'd0;
            state <= S_RX;
          end
        end
        S_TX: begin
          if (cnt == 4'd8) begin
            sda_o <= 1'b1;
            state <= S_TX_ACK;
          end else begin
            sda_o <= txsh[7];
            txsh  <= {txsh[6:0], 1'b0};
          end
        end
        S_TX_ACK: begin
          if (m_ack) begin
            sda_o <= rval[7];
            txsh  <= {rval[6:0], 1'b0};
            cnt   <= 4'd0;
            ptr   <= ptr + 8'd1;
            state <= S_TX;
          end else begin
            sda_o <= 1'b1;
            state <= S_IDLE;
          end
        end
        default: ;
      endcase
    end
  end

endmodule
