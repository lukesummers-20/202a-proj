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

  typedef enum logic [2:0] {S_IDLE, S_RX, S_ACKRX, S_TX, S_ACKTX, S_IGN} state_t;
  state_t st;

  // synchronizers and glitch filters
  logic scl_s1, scl_s2, sda_s1, sda_s2;
  logic scl_f, sda_f, scl_p, sda_p;
  logic [2:0] scl_cnt, sda_cnt;

  // protocol state
  logic [7:0] sh, txsr, ptr;
  logic [3:0] bcnt;
  logic       rw, addr_phase, wfirst;

  // edge events
  logic scl_rise, scl_fall, sda_rise, sda_fall, start_c, stop_c;
  logic [7:0] nb;

  always_comb begin
    scl_rise = scl_f & ~scl_p;
    scl_fall = ~scl_f & scl_p;
    sda_rise = sda_f & ~sda_p;
    sda_fall = ~sda_f & sda_p;
    start_c  = sda_fall & scl_f;
    stop_c   = sda_rise & scl_f;
    nb       = {sh[6:0], sda_f};
  end

  function automatic logic [7:0] rd_reg(input logic [7:0] a);
    case (a)
      8'd0:    rd_reg = reg0_o;
      8'd1:    rd_reg = reg1_o;
      8'd2:    rd_reg = reg2_o;
      8'd3:    rd_reg = reg3_o;
      8'd4:    rd_reg = reg4_i;
      8'd5:    rd_reg = reg5_i;
      8'd6:    rd_reg = reg6_i;
      8'd7:    rd_reg = reg7_i;
      default: rd_reg = 8'h00;
    endcase
  endfunction

  // synchronization and glitch filtering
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

      scl_p <= scl_f;
      sda_p <= sda_f;
    end
  end

  // protocol engine
  always_ff @(posedge clk) begin
    if (rst) begin
      st         <= S_IDLE;
      sda_o      <= 1'b1;
      ptr        <= 8'd0;
      bcnt       <= 4'd0;
      sh         <= 8'd0;
      txsr       <= 8'd0;
      rw         <= 1'b0;
      addr_phase <= 1'b0;
      wfirst     <= 1'b0;
      reg0_o     <= 8'd0;
      reg1_o     <= 8'd0;
      reg2_o     <= 8'd0;
      reg3_o     <= 8'd0;
    end else if (start_c) begin
      st         <= S_RX;
      bcnt       <= 4'd0;
      sh         <= 8'd0;
      addr_phase <= 1'b1;
      sda_o      <= 1'b1;
    end else if (stop_c) begin
      st    <= S_IDLE;
      sda_o <= 1'b1;
    end else begin
      case (st)
        S_IDLE: begin
          // wait for START
        end

        S_RX: begin
          if (scl_fall) begin
            sda_o <= 1'b1;
          end
          if (scl_rise) begin
            sh   <= nb;
            bcnt <= bcnt + 4'd1;
            if (bcnt == 4'd7) begin
              if (addr_phase) begin
                if (nb[7:1] == 7'h3C) begin
                  st      <= S_ACKRX;
                  rw      <= nb[0];
                  wfirst  <= ~nb[0];
                end else begin
                  st <= S_IGN;
                end
              end else begin
                st <= S_ACKRX;
              end
            end
          end
        end

        S_ACKRX: begin
          if (scl_fall) begin
            sda_o <= 1'b0;   // acknowledge
          end
          if (scl_rise) begin
            bcnt <= 4'd0;
            if (addr_phase) begin
              addr_phase <= 1'b0;
              if (rw) begin
                st   <= S_TX;
                txsr <= rd_reg(ptr);
                ptr  <= ptr + 8'd1;
              end else begin
                st <= S_RX;
              end
            end else begin
              st <= S_RX;
              if (wfirst) begin
                ptr    <= sh;
                wfirst <= 1'b0;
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

        S_TX: begin
          if (scl_fall) begin
            sda_o <= txsr[7];
          end
          if (scl_rise) begin
            txsr <= {txsr[6:0], 1'b0};
            bcnt <= bcnt + 4'd1;
            if (bcnt == 4'd7) begin
              st <= S_ACKTX;
            end
          end
        end

        S_ACKTX: begin
          if (scl_fall) begin
            sda_o <= 1'b1;   // release line
          end
          if (scl_rise) begin
            if (sda_f == 1'b0) begin
              st   <= S_TX;
              txsr <= rd_reg(ptr);
              ptr  <= ptr + 8'd1;
              bcnt <= 4'd0;
            end else begin
              st <= S_IGN;
            end
          end
        end

        S_IGN: begin
          sda_o <= 1'b1;
        end

        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
