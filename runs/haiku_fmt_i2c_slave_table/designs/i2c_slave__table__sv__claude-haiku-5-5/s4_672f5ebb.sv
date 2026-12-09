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
    S_IDLE,   // waiting for START
    S_RX,     // receiving a byte (address or data)
    S_ACKO,   // waiting for low phase of ack bit to drive ACK
    S_ACKH,   // ack driven; waiting for its end
    S_TX,     // transmitting a byte to master
    S_ACKI,   // waiting for master's ack/nack bit
    S_IGN     // ignoring bus until next START
  } state_t;

  state_t state;

  // glitch filter
  logic [4:0] scl_sr, sda_sr;
  logic       scl_f, sda_f;
  logic       scl_p, sda_p;

  // edge events (computed from registered values)
  logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;
  assign scl_rise = scl_f & ~scl_p;
  assign scl_fall = ~scl_f & scl_p;
  assign sda_fall = ~sda_f & sda_p;
  assign sda_rise = sda_f & ~sda_p;
  assign start_c  = sda_fall & scl_f;
  assign stop_c   = sda_rise & scl_f;

  // datapath
  logic [7:0] sh;       // receive shift register
  logic [7:0] rxb;      // full received byte at 8th bit
  logic [3:0] bitcnt;
  logic [7:0] ptr;
  logic [7:0] txsh;
  logic [7:0] nxt;      // register value selected by pointer
  logic       rw;
  logic       addr_ph;
  logic       first;

  assign rxb = {sh[6:0], sda_f};

  always_comb begin
    case (ptr)
      8'd0:    nxt = reg0_o;
      8'd1:    nxt = reg1_o;
      8'd2:    nxt = reg2_o;
      8'd3:    nxt = reg3_o;
      8'd4:    nxt = reg4_i;
      8'd5:    nxt = reg5_i;
      8'd6:    nxt = reg6_i;
      8'd7:    nxt = reg7_i;
      default: nxt = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      scl_sr   <= 5'h1F;
      sda_sr   <= 5'h1F;
      scl_f    <= 1'b1;
      sda_f    <= 1'b1;
      scl_p    <= 1'b1;
      sda_p    <= 1'b1;
      state    <= S_IDLE;
      sda_o    <= 1'b1;
      sh       <= 8'h00;
      bitcnt   <= 4'd0;
      ptr      <= 8'h00;
      txsh     <= 8'h00;
      rw       <= 1'b0;
      addr_ph  <= 1'b0;
      first    <= 1'b0;
      reg0_o   <= 8'h00;
      reg1_o   <= 8'h00;
      reg2_o   <= 8'h00;
      reg3_o   <= 8'h00;
    end else begin
      // input filters: a level must persist for 5 consecutive clk samples
      scl_sr <= {scl_sr[3:0], scl};
      sda_sr <= {sda_sr[3:0], sda_i};
      if (&{scl_sr[3:0], scl})        scl_f <= 1'b1;
      else if (~|{scl_sr[3:0], scl})  scl_f <= 1'b0;
      if (&{sda_sr[3:0], sda_i})      sda_f <= 1'b1;
      else if (~|{sda_sr[3:0], sda_i}) sda_f <= 1'b0;
      scl_p <= scl_f;
      sda_p <= sda_f;

      if (start_c) begin
        // START: begin new transfer, next byte is address
        state   <= S_RX;
        addr_ph <= 1'b1;
        bitcnt  <= 4'd0;
        sda_o   <= 1'b1;
      end else if (stop_c) begin
        state <= S_IDLE;
        sda_o <= 1'b1;
      end else begin
        case (state)
          S_IDLE, S_IGN: begin
            sda_o <= 1'b1;
          end

          S_RX: begin
            if (scl_rise) begin
              sh     <= {sh[6:0], sda_f};
              bitcnt <= bitcnt + 4'd1;
              if (bitcnt == 4'd7) begin
                // full byte received
                if (addr_ph) begin
                  if (rxb[7:1] == 7'h3C) begin
                    rw      <= rxb[0];
                    addr_ph <= 1'b0;
                    first   <= 1'b1;
                    state   <= S_ACKO;
                  end else begin
                    state <= S_IGN;
                  end
                end else begin
                  // write transfer data byte
                  if (first) begin
                    ptr   <= rxb;
                    first <= 1'b0;
                  end else begin
                    ptr <= ptr + 8'd1;
                    case (ptr)
                      8'd0: reg0_o <= rxb;
                      8'd1: reg1_o <= rxb;
                      8'd2: reg2_o <= rxb;
                      8'd3: reg3_o <= rxb;
                      default: ;
                    endcase
                  end
                  state <= S_ACKO;
                end
              end
            end
          end

          S_ACKO: begin
            if (scl_fall) begin
              sda_o <= 1'b0;   // acknowledge
              state <= S_ACKH;
            end
          end

          S_ACKH: begin
            if (scl_fall) begin
              if (rw) begin
                // read transfer: send first bit of register byte now
                sda_o  <= nxt[7];
                txsh   <= {nxt[6:0], 1'b0};
                ptr    <= ptr + 8'd1;
                bitcnt <= 4'd1;
                state  <= S_TX;
              end else begin
                sda_o  <= 1'b1;
                bitcnt <= 4'd0;
                state  <= S_RX;
              end
            end
          end

          S_TX: begin
            if (scl_fall) begin
              if (bitcnt == 4'd8) begin
                sda_o <= 1'b1;   // release after last bit
                state <= S_ACKI;
              end else begin
                sda_o  <= txsh[7];
                txsh   <= {txsh[6:0], 1'b0};
                bitcnt <= bitcnt + 4'd1;
              end
            end
          end

          S_ACKI: begin
            if (scl_rise) begin
              if (sda_f == 1'b0) begin
                // master acknowledged: send next register byte
                txsh   <= nxt;
                ptr    <= ptr + 8'd1;
                bitcnt <= 4'd0;
                state  <= S_TX;
              end else begin
                // master did not acknowledge: stop sending
                state <= S_IGN;
              end
            end
          end

          default: begin
            state <= S_IDLE;
          end
        endcase
      end
    end
  end

endmodule
