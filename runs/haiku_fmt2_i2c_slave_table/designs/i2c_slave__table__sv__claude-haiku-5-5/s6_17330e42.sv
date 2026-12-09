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

  typedef enum logic [2:0] {S_IGN, S_RX, S_ACK0, S_ACK1, S_TX, S_TXACK} state_t;
  typedef enum logic [1:0] {K_ADDR, K_PTR, K_DATA} kind_t;
  typedef enum logic [1:0] {N_IGN, N_RX, N_TX} nxt_t;

  // synchronizers and glitch filters
  logic scl_s1, scl_s2, sda_s1, sda_s2;
  logic scl_f, sda_f, scl_p, sda_p;
  logic [2:0] scl_cnt, sda_cnt;

  state_t     state;
  kind_t      kind;
  nxt_t       nxt;
  logic [7:0] ptr;
  logic [7:0] rxsh;
  logic [7:0] txsh;
  logic [7:0] rdata;
  logic [7:0] rxfull;
  logic [3:0] bitcnt;
  logic       ackv;
  logic       master_ack;
  logic       start_ev, stop_ev, rise_ev, fall_ev;
  logic [7:0] r0, r1, r2, r3;

  // input synchronization
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s1 <= 1'b1;
      scl_s2 <= 1'b1;
      sda_s1 <= 1'b1;
      sda_s2 <= 1'b1;
    end else begin
      scl_s1 <= scl;
      scl_s2 <= scl_s1;
      sda_s1 <= sda_i;
      sda_s2 <= sda_s1;
    end
  end

  // glitch filters: a level change is accepted only after 5 consecutive
  // clk cycles of the new level (pulses of 4 cycles or fewer are ignored)
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_f   <= 1'b1;
      scl_cnt <= 3'd0;
      scl_p   <= 1'b1;
      sda_f   <= 1'b1;
      sda_cnt <= 3'd0;
      sda_p   <= 1'b1;
    end else begin
      scl_p <= scl_f;
      sda_p <= sda_f;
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

  // event detection on filtered signals
  always_comb begin
    start_ev = scl_f & sda_p & ~sda_f;
    stop_ev  = scl_f & ~sda_p & sda_f;
    rise_ev  = scl_f & ~scl_p;
    fall_ev  = ~scl_f & scl_p;
  end

  // received byte including the bit currently sampled
  always_comb begin
    rxfull = {rxsh[6:0], sda_f};
  end

  // register read mux
  always_comb begin
    case (ptr)
      8'd0:    rdata = r0;
      8'd1:    rdata = r1;
      8'd2:    rdata = r2;
      8'd3:    rdata = r3;
      8'd4:    rdata = reg4_i;
      8'd5:    rdata = reg5_i;
      8'd6:    rdata = reg6_i;
      8'd7:    rdata = reg7_i;
      default: rdata = 8'h00;
    endcase
  end

  assign reg0_o = r0;
  assign reg1_o = r1;
  assign reg2_o = r2;
  assign reg3_o = r3;

  // protocol state machine
  always_ff @(posedge clk) begin
    if (rst) begin
      state      <= S_IGN;
      kind       <= K_ADDR;
      nxt        <= N_IGN;
      ptr        <= 8'd0;
      rxsh       <= 8'd0;
      txsh       <= 8'd0;
      bitcnt     <= 4'd0;
      ackv       <= 1'b1;
      master_ack <= 1'b0;
      sda_o      <= 1'b1;
      r0         <= 8'd0;
      r1         <= 8'd0;
      r2         <= 8'd0;
      r3         <= 8'd0;
    end else if (start_ev) begin
      state  <= S_RX;
      bitcnt <= 4'd0;
      kind   <= K_ADDR;
      sda_o  <= 1'b1;
    end else if (stop_ev) begin
      state <= S_IGN;
      sda_o <= 1'b1;
    end else if (rise_ev) begin
      case (state)
        S_RX: begin
          rxsh <= {rxsh[6:0], sda_f};
          if (bitcnt == 4'd7) begin
            bitcnt <= 4'd0;
            state  <= S_ACK0;
            case (kind)
              K_ADDR: begin
                if (rxfull[7:1] == 7'h3C) begin
                  ackv <= 1'b0;
                  nxt  <= rxfull[0] ? N_TX : N_RX;
                  kind <= K_PTR;
                end else begin
                  ackv <= 1'b1;
                  nxt  <= N_IGN;
                end
              end
              K_PTR: begin
                ackv <= 1'b0;
                ptr  <= rxfull;
                kind <= K_DATA;
                nxt  <= N_RX;
              end
              default: begin
                ackv <= 1'b0;
                nxt  <= N_RX;
                ptr  <= ptr + 8'd1;
                case (ptr)
                  8'd0: r0 <= rxfull;
                  8'd1: r1 <= rxfull;
                  8'd2: r2 <= rxfull;
                  8'd3: r3 <= rxfull;
                  default: ;
                endcase
              end
            endcase
          end else begin
            bitcnt <= bitcnt + 4'd1;
          end
        end
        S_TXACK: begin
          master_ack <= ~sda_f;
        end
        default: ;
      endcase
    end else if (fall_ev) begin
      case (state)
        S_ACK0: begin
          sda_o <= ackv;
          state <= S_ACK1;
        end
        S_ACK1: begin
          case (nxt)
            N_TX: begin
              sda_o  <= rdata[7];
              txsh   <= {rdata[6:0], 1'b0};
              ptr    <= ptr + 8'd1;
              bitcnt <= 4'd1;
              state  <= S_TX;
            end
            N_RX: begin
              sda_o  <= 1'b1;
              bitcnt <= 4'd0;
              state  <= S_RX;
            end
            default: begin
              sda_o <= 1'b1;
              state <= S_IGN;
            end
          endcase
        end
        S_TX: begin
          if (bitcnt == 4'd8) begin
            sda_o <= 1'b1;
            state <= S_TXACK;
          end else begin
            sda_o  <= txsh[7];
            txsh   <= {txsh[6:0], 1'b0};
            bitcnt <= bitcnt + 4'd1;
          end
        end
        S_TXACK: begin
          if (master_ack) begin
            sda_o  <= rdata[7];
            txsh   <= {rdata[6:0], 1'b0};
            ptr    <= ptr + 8'd1;
            bitcnt <= 4'd1;
            state  <= S_TX;
          end else begin
            sda_o <= 1'b1;
            state <= S_IGN;
          end
        end
        default: ;
      endcase
    end
  end

endmodule
