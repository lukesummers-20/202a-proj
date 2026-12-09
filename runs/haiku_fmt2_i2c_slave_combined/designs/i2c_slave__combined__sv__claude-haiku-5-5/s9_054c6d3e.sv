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
    S_IDLE,      // ignore bus until START
    S_RX,        // receiving a byte (bitcnt counts bits)
    S_ACK_DRV,   // byte received; wait for falling edge, drive ACK
    S_ACK_WAIT,  // ACK driven; wait for 9th rising edge
    S_TX,        // sending a data bit on each falling edge
    S_TX_REL,    // byte sent; wait for falling edge to release line
    S_TX_ACK     // wait for 9th rising edge, sample master ACK
  } state_t;

  state_t st;

  // input synchronisers and glitch filters
  logic       scl_s1, scl_s2, scl_f, scl_prev;
  logic       sda_s1, sda_s2, sda_f, sda_prev;
  logic [2:0] scl_cnt, sda_cnt;

  logic [7:0] shreg, cur_byte, ptr;
  logic [2:0] bitcnt;
  logic       is_addr, rd, first;
  logic [7:0] r0, r1, r2, r3;
  logic [7:0] tx_byte;
  logic       start_ev, stop_ev, rise_ev, fall_ev;

  assign reg0_o = r0;
  assign reg1_o = r1;
  assign reg2_o = r2;
  assign reg3_o = r3;

  always_comb begin
    rise_ev  = scl_f & ~scl_prev;
    fall_ev  = ~scl_f & scl_prev;
    start_ev = sda_prev & ~sda_f & scl_f;
    stop_ev  = ~sda_prev & sda_f & scl_f;
    case (ptr)
      8'd0:    tx_byte = r0;
      8'd1:    tx_byte = r1;
      8'd2:    tx_byte = r2;
      8'd3:    tx_byte = r3;
      8'd4:    tx_byte = reg4_i;
      8'd5:    tx_byte = reg5_i;
      8'd6:    tx_byte = reg6_i;
      8'd7:    tx_byte = reg7_i;
      default: tx_byte = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s1   <= 1'b1;
      scl_s2   <= 1'b1;
      scl_f    <= 1'b1;
      scl_prev <= 1'b1;
      scl_cnt  <= 3'd0;
      sda_s1   <= 1'b1;
      sda_s2   <= 1'b1;
      sda_f    <= 1'b1;
      sda_prev <= 1'b1;
      sda_cnt  <= 3'd0;
      st       <= S_IDLE;
      sda_o    <= 1'b1;
      ptr      <= 8'd0;
      r0       <= 8'd0;
      r1       <= 8'd0;
      r2       <= 8'd0;
      r3       <= 8'd0;
      shreg    <= 8'd0;
      cur_byte <= 8'd0;
      bitcnt   <= 3'd0;
      is_addr  <= 1'b0;
      rd       <= 1'b0;
      first    <= 1'b0;
    end else begin
      // synchronise inputs
      scl_s1 <= scl;
      scl_s2 <= scl_s1;
      sda_s1 <= sda_i;
      sda_s2 <= sda_s1;

      // glitch filter: a level must persist for 5 consecutive clk cycles
      if (scl_s2 != scl_f) begin
        if (scl_cnt == 3'd4) begin
          scl_f   <= scl_s2;
          scl_cnt <= 3'd0;
        end else begin
          scl_cnt <= scl_cnt + 3'd1;
        end
      end else begin
        scl_cnt <= 3'd0;
      end

      if (sda_s2 != sda_f) begin
        if (sda_cnt == 3'd4) begin
          sda_f   <= sda_s2;
          sda_cnt <= 3'd0;
        end else begin
          sda_cnt <= sda_cnt + 3'd1;
        end
      end else begin
        sda_cnt <= 3'd0;
      end

      scl_prev <= scl_f;
      sda_prev <= sda_f;

      if (start_ev) begin
        st      <= S_RX;
        bitcnt  <= 3'd0;
        is_addr <= 1'b1;
        sda_o   <= 1'b1;
      end else if (stop_ev) begin
        st    <= S_IDLE;
        sda_o <= 1'b1;
      end else begin
        case (st)
          S_IDLE: begin
            // nothing to do until a START
          end

          S_RX: begin
            if (rise_ev) begin
              shreg <= {shreg[6:0], sda_f};
              if (bitcnt == 3'd7) begin
                cur_byte <= {shreg[6:0], sda_f};
                st       <= S_ACK_DRV;
              end else begin
                bitcnt <= bitcnt + 3'd1;
              end
            end else if (fall_ev) begin
              sda_o <= 1'b1;   // release line during low phase
            end
          end

          S_ACK_DRV: begin
            if (fall_ev) begin
              if (is_addr) begin
                if (cur_byte[7:1] == 7'h3C) begin
                  sda_o <= 1'b0;
                  rd    <= cur_byte[0];
                  first <= 1'b1;
                  st    <= S_ACK_WAIT;
                end else begin
                  sda_o <= 1'b1;
                  st    <= S_IDLE;
                end
              end else begin
                sda_o <= 1'b0;
                st    <= S_ACK_WAIT;
                if (first) begin
                  ptr   <= cur_byte;
                  first <= 1'b0;
                end else begin
                  if (ptr[7:2] == 6'd0) begin
                    case (ptr[1:0])
                      2'd0: r0 <= cur_byte;
                      2'd1: r1 <= cur_byte;
                      2'd2: r2 <= cur_byte;
                      default: r3 <= cur_byte;
                    endcase
                  end
                  ptr <= ptr + 8'd1;
                end
              end
            end
          end

          S_ACK_WAIT: begin
            if (rise_ev) begin
              bitcnt  <= 3'd0;
              is_addr <= 1'b0;
              if (is_addr && rd) st <= S_TX;
              else               st <= S_RX;
            end
          end

          S_TX: begin
            if (fall_ev) begin
              sda_o <= tx_byte[3'd7 - bitcnt];
            end else if (rise_ev) begin
              if (bitcnt == 3'd7) st <= S_TX_REL;
              else                bitcnt <= bitcnt + 3'd1;
            end
          end

          S_TX_REL: begin
            if (fall_ev) begin
              sda_o <= 1'b1;
              st    <= S_TX_ACK;
            end
          end

          S_TX_ACK: begin
            if (rise_ev) begin
              ptr <= ptr + 8'd1;
              if (sda_f == 1'b0) begin
                st     <= S_TX;
                bitcnt <= 3'd0;
              end else begin
                st <= S_IDLE;
              end
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
