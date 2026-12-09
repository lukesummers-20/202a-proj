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
    S_DEAD,    // ignore bus until START
    S_RCV,     // receive 8 bits
    S_ACKDRV,  // ack bit: drive low on next scl falling edge
    S_ACKW,    // wait for 9th scl rising edge
    S_POST,    // after ack: release or start sending on next falling edge
    S_SEND,    // send 8 bits
    S_MACK     // wait for master ack bit
  } state_t;

  state_t st;

  // ---------------- glitch filters ----------------
  // A level change is accepted only after 5 consecutive clk samples agree,
  // so pulses of 4 clk cycles or fewer are ignored.
  logic [2:0] scl_cnt, sda_cnt;
  logic       scl_f, sda_f, scl_p, sda_p;

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_f   <= 1'b1;
      sda_f   <= 1'b1;
      scl_p   <= 1'b1;
      sda_p   <= 1'b1;
      scl_cnt <= 3'd0;
      sda_cnt <= 3'd0;
    end else begin
      scl_p <= scl_f;
      sda_p <= sda_f;
      if (scl != scl_f) begin
        if (scl_cnt == 3'd4) begin
          scl_f   <= scl;
          scl_cnt <= 3'd0;
        end else begin
          scl_cnt <= scl_cnt + 3'd1;
        end
      end else begin
        scl_cnt <= 3'd0;
      end
      if (sda_i != sda_f) begin
        if (sda_cnt == 3'd4) begin
          sda_f   <= sda_i;
          sda_cnt <= 3'd0;
        end else begin
          sda_cnt <= sda_cnt + 3'd1;
        end
      end else begin
        sda_cnt <= 3'd0;
      end
    end
  end

  // ---------------- edge events (one clk pulse) ----------------
  logic scl_rise, scl_fall, start_ev, stop_ev;
  assign scl_rise = scl_f & ~scl_p;
  assign scl_fall = ~scl_f & scl_p;
  assign start_ev = sda_p & ~sda_f & scl_f;
  assign stop_ev  = ~sda_p & sda_f & scl_f;

  // ---------------- datapath registers ----------------
  logic [3:0] cnt;        // bit counter
  logic [7:0] shreg;      // receive / transmit shift register
  logic [7:0] ptr;        // register pointer
  logic       addr_phase; // next byte is an address byte
  logic       rw;         // 1 = read transfer
  logic       first;      // next write byte is the pointer byte

  logic [7:0] rx_byte;
  assign rx_byte = {shreg[6:0], sda_f};

  logic [7:0] tx_byte;
  always_comb begin
    case (ptr)
      8'd0:    tx_byte = reg0_o;
      8'd1:    tx_byte = reg1_o;
      8'd2:    tx_byte = reg2_o;
      8'd3:    tx_byte = reg3_o;
      8'd4:    tx_byte = reg4_i;
      8'd5:    tx_byte = reg5_i;
      8'd6:    tx_byte = reg6_i;
      8'd7:    tx_byte = reg7_i;
      default: tx_byte = 8'h00;
    endcase
  end

  // ---------------- main FSM ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st         <= S_DEAD;
      sda_o      <= 1'b1;
      ptr        <= 8'd0;
      first      <= 1'b0;
      addr_phase <= 1'b0;
      rw         <= 1'b0;
      cnt        <= 4'd0;
      shreg      <= 8'd0;
      reg0_o     <= 8'd0;
      reg1_o     <= 8'd0;
      reg2_o     <= 8'd0;
      reg3_o     <= 8'd0;
    end else if (start_ev) begin
      st         <= S_RCV;
      cnt        <= 4'd0;
      addr_phase <= 1'b1;
      sda_o      <= 1'b1;
    end else if (stop_ev) begin
      st         <= S_DEAD;
      sda_o      <= 1'b1;
    end else begin
      case (st)
        S_DEAD: begin
          sda_o <= 1'b1;
        end

        S_RCV: begin
          if (scl_rise) begin
            shreg <= rx_byte;
            cnt   <= cnt + 4'd1;
            if (cnt == 4'd7) begin
              if (addr_phase) begin
                if (rx_byte[7:1] == 7'h3C) begin
                  rw         <= rx_byte[0];
                  addr_phase <= 1'b0;
                  first      <= 1'b1;
                  st         <= S_ACKDRV;
                end else begin
                  st         <= S_DEAD;
                end
              end else begin
                st <= S_ACKDRV;
                if (first) begin
                  ptr   <= rx_byte;
                  first <= 1'b0;
                end else begin
                  case (ptr)
                    8'd0:    reg0_o <= rx_byte;
                    8'd1:    reg1_o <= rx_byte;
                    8'd2:    reg2_o <= rx_byte;
                    8'd3:    reg3_o <= rx_byte;
                    default: ;
                  endcase
                  ptr <= ptr + 8'd1;
                end
              end
            end
          end
        end

        S_ACKDRV: begin
          if (scl_fall) begin
            sda_o <= 1'b0;
            st    <= S_ACKW;
          end
        end

        S_ACKW: begin
          if (scl_rise) begin
            st <= S_POST;
          end
        end

        S_POST: begin
          if (scl_fall) begin
            if (rw) begin
              sda_o <= tx_byte[7];
              shreg <= {tx_byte[6:0], 1'b0};
              ptr   <= ptr + 8'd1;
              cnt   <= 4'd0;
              st    <= S_SEND;
            end else begin
              sda_o <= 1'b1;
              cnt   <= 4'd0;
              st    <= S_RCV;
            end
          end
        end

        S_SEND: begin
          if (scl_rise) begin
            cnt <= cnt + 4'd1;
          end else if (scl_fall) begin
            if (cnt == 4'd8) begin
              sda_o <= 1'b1;
              st    <= S_MACK;
            end else begin
              sda_o <= shreg[7];
              shreg <= {shreg[6:0], 1'b0};
            end
          end
        end

        S_MACK: begin
          if (scl_rise) begin
            if (sda_f == 1'b0) begin
              // master acknowledged: send next byte on the next falling edge
              // handled by loading in the low phase below
              st <= S_POST;
              rw <= 1'b1;
            end else begin
              st <= S_DEAD;
            end
          end
        end

        default: st <= S_DEAD;
      endcase
    end
  end

endmodule
