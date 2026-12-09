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

  typedef enum logic [2:0] {S_IDLE, S_RX, S_ACK, S_TX, S_TXACK} state_t;
  state_t state;

  // synchronizers and glitch filters (pulses of 4 clk cycles or fewer are ignored)
  logic scl_s1, scl_s, scl_f, scl_fp;
  logic sda_s1, sda_s, sda_f, sda_fp;
  logic [2:0] scl_cnt, sda_cnt;

  logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;
  logic [7:0] sh, txsh, ptr, rdval;
  logic [3:0] bitcnt;
  logic is_addr, is_ptr, ackdrv, nack, ack_en;

  always_comb begin
    scl_rise = scl_f & ~scl_fp;
    scl_fall = ~scl_f & scl_fp;
    sda_fall = ~sda_f & sda_fp;
    sda_rise = sda_f & ~sda_fp;
    start_c  = sda_fall & scl_f;
    stop_c   = sda_rise & scl_f;
    ack_en   = is_addr ? (sh[7:1] == 7'h3C) : 1'b1;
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
      state   <= S_IDLE;
      sda_o   <= 1'b1;
      reg0_o  <= 8'h00;
      reg1_o  <= 8'h00;
      reg2_o  <= 8'h00;
      reg3_o  <= 8'h00;
      ptr     <= 8'h00;
      sh      <= 8'h00;
      txsh    <= 8'h00;
      bitcnt  <= 4'd0;
      is_addr <= 1'b0;
      is_ptr  <= 1'b0;
      ackdrv  <= 1'b0;
      nack    <= 1'b0;
      scl_s1  <= 1'b1;
      scl_s   <= 1'b1;
      scl_f   <= 1'b1;
      scl_fp  <= 1'b1;
      scl_cnt <= 3'd0;
      sda_s1  <= 1'b1;
      sda_s   <= 1'b1;
      sda_f   <= 1'b1;
      sda_fp  <= 1'b1;
      sda_cnt <= 3'd0;
    end else begin
      // synchronize
      scl_s1 <= scl;
      scl_s  <= scl_s1;
      sda_s1 <= sda_i;
      sda_s  <= sda_s1;

      // glitch filter for scl
      if (scl_s == scl_f) scl_cnt <= 3'd0;
      else if (scl_cnt == 3'd4) begin
        scl_f   <= scl_s;
        scl_cnt <= 3'd0;
      end else scl_cnt <= scl_cnt + 3'd1;

      // glitch filter for sda
      if (sda_s == sda_f) sda_cnt <= 3'd0;
      else if (sda_cnt == 3'd4) begin
        sda_f   <= sda_s;
        sda_cnt <= 3'd0;
      end else sda_cnt <= sda_cnt + 3'd1;

      scl_fp <= scl_f;
      sda_fp <= sda_f;

      if (start_c) begin
        state   <= S_RX;
        bitcnt  <= 4'd0;
        is_addr <= 1'b1;
        sda_o   <= 1'b1;
      end else if (stop_c) begin
        state <= S_IDLE;
        sda_o <= 1'b1;
      end else if (scl_rise) begin
        case (state)
          S_RX: begin
            sh <= {sh[6:0], sda_f};
            if (bitcnt == 4'd7) begin
              state  <= S_ACK;
              ackdrv <= 1'b0;
              bitcnt <= 4'd0;
            end else bitcnt <= bitcnt + 4'd1;
          end
          S_TXACK: nack <= sda_f;
          default: ;
        endcase
      end else if (scl_fall) begin
        case (state)
          S_ACK: begin
            if (!ackdrv) begin
              sda_o  <= ack_en ? 1'b0 : 1'b1;
              ackdrv <= 1'b1;
            end else begin
              sda_o <= 1'b1;
              if (is_addr) begin
                is_addr <= 1'b0;
                if (sh[7:1] == 7'h3C) begin
                  if (sh[0]) begin
                    // read transfer: send first bit of register at ptr
                    sda_o  <= rdval[7];
                    txsh   <= {rdval[6:0], 1'b0};
                    ptr    <= ptr + 8'd1;
                    bitcnt <= 4'd1;
                    state  <= S_TX;
                  end else begin
                    is_ptr <= 1'b1;
                    bitcnt <= 4'd0;
                    state  <= S_RX;
                  end
                end else begin
                  state <= S_IDLE;
                end
              end else begin
                // write data byte
                bitcnt <= 4'd0;
                state  <= S_RX;
                if (is_ptr) begin
                  ptr    <= sh;
                  is_ptr <= 1'b0;
                end else begin
                  ptr <= ptr + 8'd1;
                  if (ptr[7:2] == 6'd0) begin
                    case (ptr[1:0])
                      2'd0: reg0_o <= sh;
                      2'd1: reg1_o <= sh;
                      2'd2: reg2_o <= sh;
                      default: reg3_o <= sh;
                    endcase
                  end
                end
              end
            end
          end

          S_TX: begin
            if (bitcnt == 4'd8) begin
              sda_o  <= 1'b1;
              bitcnt <= 4'd0;
              state  <= S_TXACK;
            end else begin
              sda_o  <= txsh[7];
              txsh   <= {txsh[6:0], 1'b0};
              bitcnt <= bitcnt + 4'd1;
            end
          end

          S_TXACK: begin
            if (nack) begin
              state <= S_IDLE;
              sda_o <= 1'b1;
            end else begin
              sda_o  <= rdval[7];
              txsh   <= {rdval[6:0], 1'b0};
              ptr    <= ptr + 8'd1;
              bitcnt <= 4'd1;
              state  <= S_TX;
            end
          end

          default: ;
        endcase
      end
    end
  end

endmodule
