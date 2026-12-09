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

  // ---------------- transmit side ----------------
  logic [7:0] tx_mem [0:3];
  logic [1:0] tx_wp, tx_rp;
  logic [2:0] tx_cnt;
  logic       tx_busy;
  logic [5:0] tx_tcnt;
  logic [3:0] tx_bit;
  logic [7:0] tx_sh;
  logic       tx_start;
  logic       tx_push;

  // ---------------- receive side ----------------
  logic [7:0] rx_mem [0:3];
  logic [1:0] rx_wp, rx_rp;
  logic [2:0] rx_cnt;
  logic       rxd_s1, rxd_s;
  logic       rx_busy;
  logic [5:0] rx_rcnt;
  logic [3:0] rx_bit;
  logic [7:0] rx_sh;
  logic       rx_push;
  logic       rx_pop;

  // ---------------- combinational outputs and controls ----------------
  always_comb begin
    tx_full_o  = (tx_cnt == 3'd4);
    rx_empty_o = (rx_cnt == 3'd0);
    rts_o      = (rx_cnt == 3'd4);
    rx_data_o  = rx_mem[rx_rp];
  end

  always_comb begin
    tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    tx_push  = tx_wr_i && (tx_cnt != 3'd4);
    rx_pop   = rx_rd_i && (rx_cnt != 3'd0);
    rx_push  = rx_busy && (rx_rcnt == 6'd31) && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_wp     <= 2'd0;
      tx_rp     <= 2'd0;
      tx_cnt    <= 3'd0;
      tx_busy   <= 1'b0;
      tx_tcnt   <= 6'd0;
      tx_bit    <= 4'd0;
      tx_sh     <= 8'd0;
      txd_o     <= 1'b1;
      rx_wp     <= 2'd0;
      rx_rp     <= 2'd0;
      rx_cnt    <= 3'd0;
      rxd_s1    <= 1'b1;
      rxd_s     <= 1'b1;
      rx_busy   <= 1'b0;
      rx_rcnt   <= 6'd0;
      rx_bit    <= 4'd0;
      rx_sh     <= 8'd0;
    end else begin
      // input synchronizer
      rxd_s1 <= rxd_i;
      rxd_s  <= rxd_s1;

      // ---- transmit FIFO ----
      if (tx_push) begin
        tx_mem[tx_wp] <= tx_data_i;
        tx_wp         <= tx_wp + 2'd1;
      end
      if (tx_start) begin
        tx_rp <= tx_rp + 2'd1;
      end
      if (tx_push && !tx_start)
        tx_cnt <= tx_cnt + 3'd1;
      else if (!tx_push && tx_start)
        tx_cnt <= tx_cnt - 3'd1;

      // ---- transmitter ----
      if (!tx_busy) begin
        txd_o <= 1'b1;
        if (tx_start) begin
          tx_busy <= 1'b1;
          tx_tcnt <= 6'd0;
          tx_bit  <= 4'd0;
          txd_o   <= 1'b0;
          tx_sh   <= tx_mem[tx_rp];
        end
      end else if (tx_tcnt == 6'd63) begin
        tx_tcnt <= 6'd0;
        if (tx_bit == 4'd9) begin
          tx_busy <= 1'b0;
          txd_o   <= 1'b1;
        end else begin
          tx_bit <= tx_bit + 4'd1;
          txd_o  <= (tx_bit == 4'd8) ? 1'b1 : tx_sh[tx_bit[2:0]];
        end
      end else begin
        tx_tcnt <= tx_tcnt + 6'd1;
      end

      // ---- receiver ----
      if (!rx_busy) begin
        if (!rxd_s) begin
          rx_busy <= 1'b1;
          rx_rcnt <= 6'd0;
          rx_bit  <= 4'd0;
        end
      end else begin
        if (rx_rcnt == 6'd63) begin
          rx_rcnt <= 6'd0;
          rx_bit  <= rx_bit + 4'd1;
        end else begin
          rx_rcnt <= rx_rcnt + 6'd1;
        end

        if (rx_rcnt == 6'd31) begin
          if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
            rx_sh[rx_bit[2:0] - 3'd1] <= rxd_s;
          if (rx_bit == 4'd9)
            rx_busy <= 1'b0;   // stop bit sampled; frame complete
        end
      end

      // ---- receive FIFO ----
      if (rx_push) begin
        rx_mem[rx_wp] <= rx_sh;
        rx_wp         <= rx_wp + 2'd1;
      end
      if (rx_pop) begin
        rx_rp <= rx_rp + 2'd1;
      end
      if (rx_push && !rx_pop)
        rx_cnt <= rx_cnt + 3'd1;
      else if (!rx_push && rx_pop)
        rx_cnt <= rx_cnt - 3'd1;
    end
  end

endmodule
