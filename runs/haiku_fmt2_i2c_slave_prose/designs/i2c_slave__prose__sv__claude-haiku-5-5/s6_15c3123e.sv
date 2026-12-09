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

  typedef enum logic [2:0] {ST_IDLE, ST_ADDR, ST_RXPTR, ST_RXDATA, ST_TX} state_t;

  // Filtered inputs (pulses of 4 cycles or fewer are rejected)
  logic scl_s, sda_s, scl_d, sda_d;
  logic [2:0] scl_c, sda_c;

  logic scl_rise, scl_fall, start_ev, stop_ev;

  state_t     st;
  logic [3:0] cnt;
  logic [7:0] sh, txb, ptr;
  logic       ackb;
  logic [7:0] rd_cur, rd_nxt;

  function automatic logic [7:0] rdfn(input logic [7:0] p);
    case (p)
      8'd0:    rdfn = reg0_o;
      8'd1:    rdfn = reg1_o;
      8'd2:    rdfn = reg2_o;
      8'd3:    rdfn = reg3_o;
      8'd4:    rdfn = reg4_i;
      8'd5:    rdfn = reg5_i;
      8'd6:    rdfn = reg6_i;
      8'd7:    rdfn = reg7_i;
      default: rdfn = 8'h00;
    endcase
  endfunction

  // Input glitch filters: a level change is accepted only after 5 consecutive
  // clk samples of the new level.
  always_ff @(posedge clk) begin
    if (rst) begin
      scl_s <= 1'b1;
      sda_s <= 1'b1;
      scl_d <= 1'b1;
      sda_d <= 1'b1;
      scl_c <= '0;
      sda_c <= '0;
    end else begin
      scl_d <= scl_s;
      sda_d <= sda_s;
      if (scl != scl_s) begin
        if (scl_c == 3'd4) begin
          scl_s <= scl;
          scl_c <= '0;
        end else begin
          scl_c <= scl_c + 3'd1;
        end
      end else begin
        scl_c <= '0;
      end
      if (sda_i != sda_s) begin
        if (sda_c == 3'd4) begin
          sda_s <= sda_i;
          sda_c <= '0;
        end else begin
          sda_c <= sda_c + 3'd1;
        end
      end else begin
        sda_c <= '0;
      end
    end
  end

  // Edge events on filtered signals
  always_comb begin
    scl_rise = scl_s & ~scl_d;
    scl_fall = ~scl_s & scl_d;
    start_ev = ~sda_s & sda_d & scl_s;
    stop_ev  = sda_s & ~sda_d & scl_s;
  end

  // Combinational read values
  always_comb begin
    rd_cur = rdfn(ptr);
    rd_nxt = rdfn(ptr + 8'd1);
  end

  // Main protocol engine
  always_ff @(posedge clk) begin
    if (rst) begin
      st    <= ST_IDLE;
      cnt   <= '0;
      sh    <= '0;
      txb   <= '0;
      ackb  <= 1'b0;
      ptr   <= '0;
      reg0_o <= '0;
      reg1_o <= '0;
      reg2_o <= '0;
      reg3_o <= '0;
      sda_o <= 1'b1;
    end else if (start_ev) begin
      st    <= ST_ADDR;
      cnt   <= '0;
      sda_o <= 1'b1;
    end else if (stop_ev) begin
      st    <= ST_IDLE;
      cnt   <= '0;
      sda_o <= 1'b1;
    end else if (scl_rise) begin
      case (st)
        ST_ADDR, ST_RXPTR, ST_RXDATA: begin
          if (cnt < 4'd8) sh <= {sh[6:0], sda_s};
          cnt <= cnt + 4'd1;
        end
        ST_TX: begin
          if (cnt == 4'd8) ackb <= sda_s;
          cnt <= cnt + 4'd1;
        end
        default: ;
      endcase
    end else if (scl_fall) begin
      case (st)
        ST_ADDR: begin
          if (cnt == 4'd8) begin
            if (sh[7:1] == 7'h3C) begin
              sda_o <= 1'b0;
            end else begin
              st    <= ST_IDLE;
              sda_o <= 1'b1;
            end
          end else if (cnt == 4'd9) begin
            cnt <= '0;
            if (sh[0]) begin
              st    <= ST_TX;
              txb   <= rd_cur;
              sda_o <= rd_cur[7];
            end else begin
              st    <= ST_RXPTR;
              sda_o <= 1'b1;
            end
          end
        end

        ST_RXPTR, ST_RXDATA: begin
          if (cnt == 4'd8) begin
            sda_o <= 1'b0;
            if (st == ST_RXPTR) begin
              ptr <= sh;
            end else begin
              if (ptr < 8'd4) begin
                case (ptr[1:0])
                  2'd0: reg0_o <= sh;
                  2'd1: reg1_o <= sh;
                  2'd2: reg2_o <= sh;
                  default: reg3_o <= sh;
                endcase
              end
              ptr <= ptr + 8'd1;
            end
          end else if (cnt == 4'd9) begin
            sda_o <= 1'b1;
            cnt   <= '0;
            st    <= ST_RXDATA;
          end
        end

        ST_TX: begin
          if (cnt == 4'd8) begin
            sda_o <= 1'b1;
          end else if (cnt == 4'd9) begin
            ptr <= ptr + 8'd1;
            cnt <= '0;
            if (!ackb) begin
              txb   <= rd_nxt;
              sda_o <= rd_nxt[7];
            end else begin
              st    <= ST_IDLE;
              sda_o <= 1'b1;
            end
          end else begin
            sda_o <= txb[7 - cnt[2:0]];
          end
        end

        default: ;
      endcase
    end
  end

endmodule
