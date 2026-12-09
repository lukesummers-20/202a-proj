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
    S_IDLE,   // waiting for START, ignores bus
    S_RX,     // receiving a byte, sampled on scl rising edge
    S_ACK1,   // wait falling edge: drive ACK / release for 9th pulse
    S_ACK2,   // wait rising edge of 9th pulse: check master ACK in read mode
    S_ACK3,   // wait falling edge after 9th pulse: release or start sending
    S_TXB,    // wait falling edge: drive next data bit
    S_TXR     // wait rising edge: bit completed
  } state_t;

  state_t state;

  // glitch filters and edge detection
  logic [4:0] scl_w, sda_w;
  logic       scl_f, sda_f, scl_p, sda_p;
  logic       scl_rise, scl_fall, sda_fall, sda_rise, start_ev, stop_ev;

  // protocol state
  logic [7:0] ptr;
  logic [7:0] sh;
  logic [7:0] tx_sh;
  logic [2:0] bitcnt;
  logic       is_addr, is_ptr, is_tx, ack_data;
  logic [7:0] rd;

  // glitch filter: a level changes only after 5 identical consecutive samples
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_w <= 5'h1F;
      sda_w <= 5'h1F;
      scl_f <= 1'b1;
      sda_f <= 1'b1;
      scl_p <= 1'b1;
      sda_p <= 1'b1;
    end else begin
      scl_w <= {scl_w[3:0], scl};
      sda_w <= {sda_w[3:0], sda_i};
      if ({scl_w[3:0], scl} == 5'h1F)      scl_f <= 1'b1;
      else if ({scl_w[3:0], scl} == 5'h00) scl_f <= 1'b0;
      if ({sda_w[3:0], sda_i} == 5'h1F)      sda_f <= 1'b1;
      else if ({sda_w[3:0], sda_i} == 5'h00) sda_f <= 1'b0;
      scl_p <= scl_f;
      sda_p <= sda_f;
    end
  end

  always_comb begin
    scl_rise = scl_f & ~scl_p;
    scl_fall = ~scl_f & scl_p;
    sda_fall = ~sda_f & sda_p;
    sda_rise = sda_f & ~sda_p;
    start_ev = sda_fall & scl_f;
    stop_ev  = sda_rise & scl_f;
  end

  // read data selected by the pointer
  always_comb begin
    case (ptr)
      8'd0:    rd = reg0_o;
      8'd1:    rd = reg1_o;
      8'd2:    rd = reg2_o;
      8'd3:    rd = reg3_o;
      8'd4:    rd = reg4_i;
      8'd5:    rd = reg5_i;
      8'd6:    rd = reg6_i;
      8'd7:    rd = reg7_i;
      default: rd = 8'h00;
    endcase
  end

  // protocol engine
  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      sda_o    <= 1'b1;
      ptr      <= 8'd0;
      reg0_o   <= 8'h00;
      reg1_o   <= 8'h00;
      reg2_o   <= 8'h00;
      reg3_o   <= 8'h00;
      sh       <= 8'h00;
      tx_sh    <= 8'h00;
      bitcnt   <= 3'd0;
      is_addr  <= 1'b0;
      is_ptr   <= 1'b0;
      is_tx    <= 1'b0;
      ack_data <= 1'b0;
    end else if (start_ev) begin
      state   <= S_RX;
      sda_o   <= 1'b1;
      bitcnt  <= 3'd0;
      is_addr <= 1'b1;
      sh      <= 8'h00;
    end else if (stop_ev) begin
      state <= S_IDLE;
      sda_o <= 1'b1;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore everything until START
        end

        S_RX: begin
          if (scl_rise) begin
            sh <= {sh[6:0], sda_f};
            if (bitcnt == 3'd7) begin
              state <= S_ACK1;
            end else begin
              bitcnt <= bitcnt + 3'd1;
            end
          end
        end

        S_ACK1: begin
          if (scl_fall) begin
            state <= S_ACK2;
            if (is_addr) begin
              ack_data <= 1'b0;
              if (sh[7:1] == 7'h3C) begin
                sda_o   <= 1'b0;
                is_tx   <= sh[0];
                is_ptr  <= 1'b1;
                is_addr <= 1'b0;
              end else begin
                sda_o <= 1'b1;
                state <= S_IDLE;
              end
            end else begin
              ack_data <= 1'b1;
              if (is_tx) begin
                sda_o <= 1'b1;
              end else begin
                sda_o <= 1'b0;
                if (is_ptr) begin
                  ptr    <= sh;
                  is_ptr <= 1'b0;
                end else begin
                  case (ptr)
                    8'd0: reg0_o <= sh;
                    8'd1: reg1_o <= sh;
                    8'd2: reg2_o <= sh;
                    8'd3: reg3_o <= sh;
                    default: ;
                  endcase
                  ptr <= ptr + 8'd1;
                end
              end
            end
          end
        end

        S_ACK2: begin
          if (scl_rise) begin
            if (ack_data && is_tx && sda_f) begin
              // master did not acknowledge: stop sending until next START
              state <= S_IDLE;
            end else begin
              state <= S_ACK3;
            end
          end
        end

        S_ACK3: begin
          if (scl_fall) begin
            if (is_tx) begin
              sda_o  <= rd[7];
              tx_sh  <= {rd[6:0], 1'b0};
              ptr    <= ptr + 8'd1;
              bitcnt <= 3'd0;
              state  <= S_TXR;
            end else begin
              sda_o  <= 1'b1;
              bitcnt <= 3'd0;
              sh     <= 8'h00;
              state  <= S_RX;
            end
          end
        end

        S_TXB: begin
          if (scl_fall) begin
            sda_o <= tx_sh[7];
            tx_sh <= {tx_sh[6:0], 1'b0};
            state <= S_TXR;
          end
        end

        S_TXR: begin
          if (scl_rise) begin
            if (bitcnt == 3'd7) begin
              state <= S_ACK1;
            end else begin
              bitcnt <= bitcnt + 3'd1;
              state  <= S_TXB;
            end
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

endmodule
