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

  typedef enum logic [1:0] {S_IDLE, S_ADDR, S_RX, S_TX} state_t;
  state_t state;

  // ---------------- input glitch filters ----------------
  // An input change is accepted only after it has persisted for 5 consecutive
  // clk cycles, so pulses of 4 cycles or fewer are ignored.
  logic       scl_s, sda_s;
  logic       scl_prev, sda_prev;
  logic [2:0] scl_cnt, sda_cnt;

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s   <= 1'b1;
      sda_s   <= 1'b1;
      scl_cnt <= 3'd0;
      sda_cnt <= 3'd0;
    end else begin
      if (scl != scl_s) begin
        if (scl_cnt == 3'd4) begin
          scl_s   <= scl;
          scl_cnt <= 3'd0;
        end else begin
          scl_cnt <= scl_cnt + 3'd1;
        end
      end else begin
        scl_cnt <= 3'd0;
      end

      if (sda_i != sda_s) begin
        if (sda_cnt == 3'd4) begin
          sda_s   <= sda_i;
          sda_cnt <= 3'd0;
        end else begin
          sda_cnt <= sda_cnt + 3'd1;
        end
      end else begin
        sda_cnt <= 3'd0;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
    end else begin
      scl_prev <= scl_s;
      sda_prev <= sda_s;
    end
  end

  // ---------------- bus events ----------------
  logic ev_start, ev_stop, ev_rise, ev_fall;

  always_comb begin
    ev_start = sda_prev & ~sda_s & scl_s;
    ev_stop  = ~sda_prev & sda_s & scl_s;
    ev_rise  = scl_s & ~scl_prev;
    ev_fall  = ~scl_s & scl_prev;
  end

  // ---------------- datapath state ----------------
  logic [3:0] bitcnt;     // number of scl rising edges seen in current byte (0..9)
  logic [7:0] sh;         // shift register
  logic       rw_r;       // 1 = read transfer
  logic       first_r;    // first byte after address in a write transfer
  logic [7:0] ptr;        // register pointer
  logic [7:0] byte_in;
  logic [7:0] rd_val;

  always_comb begin
    byte_in = {sh[6:0], sda_s};
  end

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

  // ---------------- protocol FSM ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      sda_o   <= 1'b1;
      bitcnt  <= 4'd0;
      sh      <= 8'd0;
      rw_r    <= 1'b0;
      first_r <= 1'b0;
      ptr     <= 8'd0;
      reg0_o  <= 8'd0;
      reg1_o  <= 8'd0;
      reg2_o  <= 8'd0;
      reg3_o  <= 8'd0;
    end else if (ev_start) begin
      state   <= S_ADDR;
      bitcnt  <= 4'd0;
      sda_o   <= 1'b1;
    end else if (ev_stop) begin
      state   <= S_IDLE;
      sda_o   <= 1'b1;
    end else begin
      case (state)
        S_IDLE: begin
          // ignore everything until the next START
        end

        S_ADDR: begin
          if (ev_rise) begin
            if (bitcnt < 4'd8) begin
              sh     <= byte_in;
              bitcnt <= bitcnt + 4'd1;
              if (bitcnt == 4'd7) begin
                rw_r <= sda_s;
                if (byte_in[7:1] != 7'h3C) state <= S_IDLE;
              end
            end else if (bitcnt == 4'd8) begin
              bitcnt <= 4'd9;
            end
          end else if (ev_fall) begin
            if (bitcnt == 4'd8) begin
              sda_o <= 1'b0;                 // acknowledge address
            end else if (bitcnt == 4'd9) begin
              bitcnt <= 4'd0;
              if (rw_r) begin
                state <= S_TX;
                sh    <= rd_val;
                sda_o <= rd_val[7];
              end else begin
                state   <= S_RX;
                first_r <= 1'b1;
                sda_o   <= 1'b1;
              end
            end
          end
        end

        S_RX: begin
          if (ev_rise) begin
            if (bitcnt < 4'd8) begin
              sh     <= byte_in;
              bitcnt <= bitcnt + 4'd1;
              if (bitcnt == 4'd7) begin
                if (first_r) begin
                  ptr     <= byte_in;
                  first_r <= 1'b0;
                end else begin
                  ptr <= ptr + 8'd1;
                  if (ptr == 8'd0) reg0_o <= byte_in;
                  else if (ptr == 8'd1) reg1_o <= byte_in;
                  else if (ptr == 8'd2) reg2_o <= byte_in;
                  else if (ptr == 8'd3) reg3_o <= byte_in;
                end
              end
            end else if (bitcnt == 4'd8) begin
              bitcnt <= 4'd9;
            end
          end else if (ev_fall) begin
            if (bitcnt == 4'd8) begin
              sda_o <= 1'b0;                 // acknowledge data byte
            end else if (bitcnt == 4'd9) begin
              sda_o  <= 1'b1;
              bitcnt <= 4'd0;
            end
          end
        end

        S_TX: begin
          if (ev_rise) begin
            if (bitcnt < 4'd8) begin
              bitcnt <= bitcnt + 4'd1;
            end else if (bitcnt == 4'd8) begin
              if (sda_s == 1'b0) begin   // master acknowledged
                bitcnt <= 4'd9;
                ptr    <= ptr + 8'd1;
              end else begin             // master not acknowledged
                state <= S_IDLE; ptr <= ptr + 8'd1;
              end
            end
          end else if (ev_fall) begin
            if (bitcnt == 4'd8) begin
              sda_o <= 1'b1;             // release after last bit / during master ack
            end else if (bitcnt == 4'd9) begin
              bitcnt <= 4'd0;
              sh     <= rd_val;
              sda_o  <= rd_val[7];
            end else if (bitcnt != 4'd0) begin
              sda_o <= sh[3'd7 - bitcnt[2:0]];
            end
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

endmodule
