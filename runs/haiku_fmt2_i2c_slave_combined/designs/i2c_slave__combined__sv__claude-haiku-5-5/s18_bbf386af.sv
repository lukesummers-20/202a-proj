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
    S_IDLE  = 3'd0,
    S_RX    = 3'd1,
    S_ACKW  = 3'd2,
    S_ACKD  = 3'd3,
    S_TX    = 3'd4,
    S_TXREL = 3'd5,
    S_TXACK = 3'd6
  } state_t;

  typedef enum logic [1:0] {
    K_ADDR = 2'd0,
    K_PTR  = 2'd1,
    K_DATA = 2'd2
  } kind_t;

  typedef enum logic {
    AF_RX = 1'b0,
    AF_TX = 1'b1
  } after_t;

  state_t        st;
  kind_t         kind;
  after_t        after_ack;
  logic [2:0]    bcnt;
  logic [7:0]    sh;
  logic [7:0]    ptr;
  logic          rd;
  logic [7:0]    byte_v;

  // ---------------- input synchronisation and glitch filter ----------------
  logic scl_s, sda_s;          // registered raw inputs
  logic scl_f, sda_f;          // filtered levels
  logic scl_p, sda_p;          // previous filtered levels
  logic [2:0] scl_c, sda_c;    // stability counters

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s <= 1'b1;
      sda_s <= 1'b1;
      scl_f <= 1'b1;
      sda_f <= 1'b1;
      scl_p <= 1'b1;
      sda_p <= 1'b1;
      scl_c <= 3'd0;
      sda_c <= 3'd0;
    end else begin
      scl_s <= scl;
      sda_s <= sda_i;
      scl_p <= scl_f;
      sda_p <= sda_f;

      // a level change is accepted only after 5 consecutive samples of the new value
      if (scl_s == scl_f) begin
        scl_c <= 3'd0;
      end else begin
        if (scl_c == 3'd4) begin
          scl_f <= scl_s;
          scl_c <= 3'd0;
        end else begin
          scl_c <= scl_c + 3'd1;
        end
      end

      if (sda_s == sda_f) begin
        sda_c <= 3'd0;
      end else begin
        if (sda_c == 3'd4) begin
          sda_f <= sda_s;
          sda_c <= 3'd0;
        end else begin
          sda_c <= sda_c + 3'd1;
        end
      end
    end
  end

  // ---------------- event detection ----------------
  logic scl_rise, scl_fall, sda_rise, sda_fall, start_c, stop_c;

  always_comb begin
    scl_rise = scl_f & ~scl_p;
    scl_fall = ~scl_f & scl_p;
    sda_rise = sda_f & ~sda_p;
    sda_fall = ~sda_f & sda_p;
    start_c  = sda_fall & scl_f;
    stop_c   = sda_rise & scl_f;
    byte_v   = {sh[6:0], sda_f};
  end

  // ---------------- read data mux ----------------
  function automatic logic [7:0] rdata(input logic [7:0] p);
    case (p)
      8'd0:    rdata = reg0_o;
      8'd1:    rdata = reg1_o;
      8'd2:    rdata = reg2_o;
      8'd3:    rdata = reg3_o;
      8'd4:    rdata = reg4_i;
      8'd5:    rdata = reg5_i;
      8'd6:    rdata = reg6_i;
      8'd7:    rdata = reg7_i;
      default: rdata = 8'h00;
    endcase
  endfunction

  // ---------------- protocol state machine ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st        <= S_IDLE;
      kind      <= K_ADDR;
      after_ack <= AF_RX;
      bcnt      <= 3'd0;
      sh        <= 8'd0;
      ptr       <= 8'd0;
      rd        <= 1'b0;
      sda_o     <= 1'b1;
      reg0_o    <= 8'd0;
      reg1_o    <= 8'd0;
      reg2_o    <= 8'd0;
      reg3_o    <= 8'd0;
    end else if (start_c) begin
      st    <= S_RX;
      kind  <= K_ADDR;
      bcnt  <= 3'd0;
      sda_o <= 1'b1;
    end else if (stop_c) begin
      st    <= S_IDLE;
      sda_o <= 1'b1;
    end else begin
      case (st)
        S_IDLE: begin
          sda_o <= 1'b1;
        end

        // receiving a byte: sample on rising edges of scl
        S_RX: begin
          if (scl_rise) begin
            sh   <= {sh[6:0], sda_f};
            bcnt <= bcnt + 3'd1;
            if (bcnt == 3'd7) begin
              case (kind)
                K_ADDR: begin
                  if (byte_v[7:1] == 7'h3C) begin
                    rd        <= byte_v[0];
                    after_ack <= byte_v[0] ? AF_TX : AF_RX;
                    kind      <= K_PTR;
                    st        <= S_ACKW;
                  end else begin
                    st <= S_IDLE;
                  end
                end
                K_PTR: begin
                  ptr       <= byte_v;
                  kind      <= K_DATA;
                  after_ack <= AF_RX;
                  st        <= S_ACKW;
                end
                default: begin // K_DATA
                  case (ptr)
                    8'd0: reg0_o <= byte_v;
                    8'd1: reg1_o <= byte_v;
                    8'd2: reg2_o <= byte_v;
                    8'd3: reg3_o <= byte_v;
                    default: ;
                  endcase
                  ptr       <= ptr + 8'd1;
                  after_ack <= AF_RX;
                  st        <= S_ACKW;
                end
              endcase
            end
          end
        end

        // drive the acknowledge (low) at the falling edge after the 8th bit
        S_ACKW: begin
          if (scl_fall) begin
            sda_o <= 1'b0;
            st    <= S_ACKD;
          end
        end

        // end of acknowledge pulse
        S_ACKD: begin
          if (scl_fall) begin
            if (after_ack == AF_TX) begin
              sh    <= rdata(ptr);
              ptr   <= ptr + 8'd1;
              sda_o <= rdata(ptr)[7];
              bcnt  <= 3'd0;
              st    <= S_TX;
            end else begin
              sda_o <= 1'b1;
              bcnt  <= 3'd0;
              st    <= S_RX;
            end
          end
        end

        // transmitting a byte: change data on falling edges
        S_TX: begin
          if (scl_fall) begin
            sda_o <= sh[7];
          end else if (scl_rise) begin
            sh   <= {sh[6:0], 1'b0};
            bcnt <= bcnt + 3'd1;
            if (bcnt == 3'd7) st <= S_TXREL;
          end
        end

        // release the line after the last bit
        S_TXREL: begin
          if (scl_fall) begin
            sda_o <= 1'b1;
            st    <= S_TXACK;
          end
        end

        // sample master's acknowledge
        S_TXACK: begin
          if (scl_fall) begin
            sh    <= rdata(ptr);
            ptr   <= ptr + 8'd1;
            sda_o <= rdata(ptr)[7];
            bcnt  <= 3'd0;
            st    <= S_TX;
          end else if (scl_rise && sda_f) begin
            st <= S_IDLE;
          end
        end

        default: begin
          st    <= S_IDLE;
          sda_o <= 1'b1;
        end
      endcase
    end
  end

endmodule
