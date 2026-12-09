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

  // synchronizer / glitch filter state
  logic scl_s1, scl_s2, sda_s1, sda_s2;
  logic [2:0] scl_cnt, sda_cnt;
  logic scl_f, sda_f, scl_p, sda_p;

  // events
  logic scl_rise, scl_fall, start_ev, stop_ev;

  // FSM datapath
  logic [3:0] bitcnt;
  logic [7:0] sh, txsh, ptr, txdata, rxbyte;
  logic is_addr, rd, first, ph, mack;

  // ---------------- input synchronizer and glitch filter ----------------
  // A level change is accepted only after the new level has been seen
  // on 5 consecutive samples, so pulses of 4 clk cycles or fewer are ignored.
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

  // ---------------- event detection ----------------
  always_comb begin
    scl_rise = scl_f & ~scl_p;
    scl_fall = ~scl_f & scl_p;
    start_ev = sda_p & ~sda_f & scl_f;
    stop_ev  = ~sda_p & sda_f & scl_f;
    rxbyte   = {sh[6:0], sda_f};
    case (ptr)
      8'd0:    txdata = reg0_o;
      8'd1:    txdata = reg1_o;
      8'd2:    txdata = reg2_o;
      8'd3:    txdata = reg3_o;
      8'd4:    txdata = reg4_i;
      8'd5:    txdata = reg5_i;
      8'd6:    txdata = reg6_i;
      8'd7:    txdata = reg7_i;
      default: txdata = 8'h00;
    endcase
  end

  // ---------------- I2C slave protocol FSM ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      sda_o   <= 1'b1;
      ptr     <= 8'd0;
      reg0_o  <= 8'd0;
      reg1_o  <= 8'd0;
      reg2_o  <= 8'd0;
      reg3_o  <= 8'd0;
      bitcnt  <= 4'd0;
      sh      <= 8'd0;
      txsh    <= 8'd0;
      is_addr <= 1'b0;
      rd      <= 1'b0;
      first   <= 1'b0;
      ph      <= 1'b0;
      mack    <= 1'b1;
    end else if (start_ev) begin
      state   <= S_RX;
      sda_o   <= 1'b1;
      bitcnt  <= 4'd0;
      is_addr <= 1'b1;
      rd      <= 1'b0;
      first   <= 1'b0;
      ph      <= 1'b0;
    end else if (stop_ev) begin
      state <= S_IDLE;
      sda_o <= 1'b1;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore everything until the next START
        end

        // receive 8 bits, sampled on rising edges of scl
        S_RX: begin
          if (scl_rise) begin
            sh <= rxbyte;
            if (bitcnt == 4'd7) begin
              bitcnt <= 4'd0;
              if (is_addr) begin
                if (rxbyte[7:1] == 7'h3C) begin
                  is_addr <= 1'b0;
                  rd      <= rxbyte[0];
                  first   <= ~rxbyte[0];
                  state   <= S_ACK;
                  ph      <= 1'b0;
                end else begin
                  state <= S_IDLE;
                end
              end else begin
                state <= S_ACK;
                ph    <= 1'b0;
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
              end
            end else begin
              bitcnt <= bitcnt + 4'd1;
            end
          end
        end

        // acknowledge bit driven by this device (ph=0: drive low, ph=1: release)
        S_ACK: begin
          if (scl_fall) begin
            if (!ph) begin
              sda_o <= 1'b0;
              ph    <= 1'b1;
            end else begin
              ph <= 1'b0;
              if (rd) begin
                state  <= S_TX;
                sda_o  <= txdata[7];
                txsh   <= {txdata[6:0], 1'b0};
                bitcnt <= 4'd1;
                ptr    <= ptr + 8'd1;
              end else begin
                state  <= S_RX;
                sda_o  <= 1'b1;
                bitcnt <= 4'd0;
              end
            end
          end
        end

        // transmit 8 bits, changed on falling edges of scl
        S_TX: begin
          if (scl_fall) begin
            if (bitcnt == 4'd8) begin
              sda_o  <= 1'b1;
              state  <= S_TXACK;
              bitcnt <= 4'd0;
            end else begin
              sda_o  <= txsh[7];
              txsh   <= {txsh[6:0], 1'b0};
              bitcnt <= bitcnt + 4'd1;
            end
          end
        end

        // master acknowledge bit of a read byte
        S_TXACK: begin
          if (scl_rise) begin
            mack <= ~sda_f;
          end else if (scl_fall) begin
            if (mack) begin
              state  <= S_TX;
              sda_o  <= txdata[7];
              txsh   <= {txdata[6:0], 1'b0};
              bitcnt <= 4'd1;
              ptr    <= ptr + 8'd1;
            end else begin
              state <= S_IDLE;
              sda_o <= 1'b1;
            end
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

endmodule
