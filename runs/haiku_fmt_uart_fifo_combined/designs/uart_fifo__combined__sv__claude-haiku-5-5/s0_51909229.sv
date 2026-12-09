module uart_fifo (
    input  logic       clk,        // system clock
    input  logic       rst,        // active-high synchronous reset
    input  logic       rxd_i,      // serial data in (idle 1)
    output logic       txd_o,      // serial data out (idle 1)
    input  logic       cts_i,      // 1 = do not start a new transmit frame
    output logic       rts_o,      // 1 = receive FIFO is full
    input  logic [7:0] tx_data_i,  // byte to transmit
    input  logic       tx_wr_i,    // write tx_data_i into the transmit FIFO
    output logic       tx_full_o,  // transmit FIFO is full
    output logic [7:0] rx_data_o,  // oldest received byte
    input  logic       rx_rd_i,    // remove the oldest received byte
    output logic       rx_empty_o  // receive FIFO is empty
);

  // ---------------- Transmit side ----------------
  logic [7:0] tmem [4];
  logic [1:0] twp, trp;
  logic [2:0] tcnt;
  logic       tbusy;
  logic [9:0] tsr;
  logic [5:0] tcyc;
  logic [3:0] tbit;
  logic       tpop;

  assign tpop = !tbusy && !cts_i && (tcnt != 3'd0);

  always_ff @(posedge clk) begin
    if (rst) begin
      twp   <= 2'd0;
      trp   <= 2'd0;
      tcnt  <= 3'd0;
      tbusy <= 1'b0;
      tsr   <= 10'h3FF;
      tcyc  <= 6'd0;
      tbit  <= 4'd0;
    end else begin
      if (tx_wr_i) begin
        tmem[twp] <= tx_data_i;
        twp <= twp + 2'd1;
      end

      if (tpop) begin
        trp <= trp + 2'd1;
      end

      case ({tx_wr_i, tpop})
        2'b10:   tcnt <= tcnt + 3'd1;
        2'b01:   tcnt <= tcnt - 3'd1;
        default: tcnt <= tcnt;
      endcase

      if (!tbusy) begin
        if (tpop) begin
          tbusy <= 1'b1;
          tsr   <= {1'b1, tmem[trp], 1'b0};
          tcyc  <= 6'd0;
          tbit  <= 4'd0;
        end
      end else begin
        if (tcyc == 6'd63) begin
          tcyc <= 6'd0;
          tsr  <= {1'b1, tsr[9:1]};
          if (tbit == 4'd9) begin
            tbusy <= 1'b0;
          end else begin
            tbit <= tbit + 4'd1;
          end
        end else begin
          tcyc <= tcyc + 6'd1;
        end
      end
    end
  end

  always_comb begin
    txd_o     = tbusy ? tsr[0] : 1'b1;
    tx_full_o = (tcnt == 3'd4);
  end

  // ---------------- Receive side ----------------
  logic       rxs1, rxs2;
  logic       rbusy;
  logic [5:0] rcyc;
  logic [3:0] rbit;
  logic [7:0] rsr;
  logic [7:0] rmem [4];
  logic [1:0] rwp, rrp;
  logic [2:0] rcnt;
  logic       rpush;

  assign rpush = rbusy && (rcyc == 6'd31) && (rbit == 4'd9) && (rcnt != 3'd4);

  always_ff @(posedge clk) begin
    if (rst) begin
      rxs1  <= 1'b1;
      rxs2  <= 1'b1;
    end else begin
      rxs1 <= rxd_i;
      rxs2 <= rxs1;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      rbusy <= 1'b0;
      rcyc  <= 6'd0;
      rbit  <= 4'd0;
      rwp   <= 2'd0;
      rrp   <= 2'd0;
      rcnt  <= 3'd0;
    end else begin
      if (rpush) begin
        rmem[rwp] <= rsr;
        rwp <= rwp + 2'd1;
      end

      if (rx_rd_i) begin
        rrp <= rrp + 2'd1;
      end

      case ({rpush, rx_rd_i})
        2'b10:   rcnt <= rcnt + 3'd1;
        2'b01:   rcnt <= rcnt - 3'd1;
        default: rcnt <= rcnt;
      endcase

      if (!rbusy) begin
        if (!rxs2) begin
          rbusy <= 1'b1;
          rcyc  <= 6'd0;
          rbit  <= 4'd0;
        end
      end else begin
        if (rcyc == 6'd63) begin
          rcyc <= 6'd0;
          rbit <= rbit + 4'd1;
        end else begin
          rcyc <= rcyc + 6'd1;
        end

        if (rcyc == 6'd31) begin
          if (rbit == 4'd0) begin
            if (rxs2) rbusy <= 1'b0;       // false start
          end else if (rbit <= 4'd8) begin
            rsr[rbit - 4'd1] <= rxs2;
          end else begin
            rbusy <= 1'b0;                 // stop bit sampled
          end
        end
      end
    end
  end

  always_comb begin
    rx_empty_o = (rcnt == 3'd0);
    rts_o      = (rcnt == 3'd4);
    rx_data_o  = rmem[rrp];
  end

endmodule
