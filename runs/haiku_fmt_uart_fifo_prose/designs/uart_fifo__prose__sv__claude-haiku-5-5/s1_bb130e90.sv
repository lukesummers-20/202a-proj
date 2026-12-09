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

  typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

  // ---------------- Transmit side ----------------
  logic [7:0] tx_mem [4];
  logic [1:0] tx_wp, tx_rp;
  logic [2:0] tx_cnt;
  state_t     tx_st;
  logic [5:0] tx_tmr;
  logic [3:0] tx_bidx;
  logic [7:0] tx_sh;
  logic       tx_push, tx_pop;

  assign tx_full_o = (tx_cnt == 3'd4);
  assign tx_push   = tx_wr_i && !tx_full_o;
  assign tx_pop    = (tx_st == S_IDLE) && !cts_i && (tx_cnt != 3'd0);

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_wp   <= 2'd0;
      tx_rp   <= 2'd0;
      tx_cnt  <= 3'd0;
      tx_st   <= S_IDLE;
      tx_tmr  <= 6'd0;
      tx_bidx <= 4'd0;
      tx_sh   <= 8'd0;
      txd_o   <= 1'b1;
    end else begin
      if (tx_push) begin
        tx_mem[tx_wp] <= tx_data_i;
        tx_wp         <= tx_wp + 2'd1;
      end
      if (tx_pop)
        tx_rp <= tx_rp + 2'd1;

      if (tx_push && !tx_pop)
        tx_cnt <= tx_cnt + 3'd1;
      else if (!tx_push && tx_pop)
        tx_cnt <= tx_cnt - 3'd1;

      if (tx_st == S_IDLE) begin
        txd_o <= 1'b1;
        if (tx_pop) begin
          tx_st   <= S_BUSY;
          tx_tmr  <= 6'd0;
          tx_bidx <= 4'd0;
          tx_sh   <= tx_mem[tx_rp];
          txd_o   <= 1'b0;   // start bit
        end
      end else begin
        if (tx_tmr == 6'd63) begin
          tx_tmr <= 6'd0;
          if (tx_bidx == 4'd9) begin
            tx_st <= S_IDLE;
            txd_o <= 1'b1;   // stop bit completed
          end else begin
            tx_bidx <= tx_bidx + 4'd1;
            if (tx_bidx < 4'd8)
              txd_o <= tx_sh[tx_bidx[2:0]];
            else
              txd_o <= 1'b1; // stop bit
          end
        end else begin
          tx_tmr <= tx_tmr + 6'd1;
        end
      end
    end
  end

  // ---------------- Receive side ----------------
  logic       rx_s1, rx_s2;
  logic [7:0] rx_mem [4];
  logic [1:0] rx_wp, rx_rp;
  logic [2:0] rx_cnt;
  state_t     rx_st;
  logic [5:0] rx_tmr;
  logic [3:0] rx_bidx;
  logic [7:0] rx_sh;
  logic       rx_done, rx_push, rx_pop;

  assign rx_empty_o = (rx_cnt == 3'd0);
  assign rts_o      = (rx_cnt == 3'd4);
  assign rx_data_o  = rx_mem[rx_rp];
  assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
  assign rx_done    = (rx_st == S_BUSY) && (rx_bidx == 4'd9) && (rx_tmr == 6'd31);
  assign rx_push    = rx_done && (rx_cnt != 3'd4);

  always_ff @(posedge clk) begin
    if (rst) begin
      rx_s1   <= 1'b1;
      rx_s2   <= 1'b1;
      rx_wp   <= 2'd0;
      rx_rp   <= 2'd0;
      rx_cnt  <= 3'd0;
      rx_st   <= S_IDLE;
      rx_tmr  <= 6'd0;
      rx_bidx <= 4'd0;
      rx_sh   <= 8'd0;
    end else begin
      rx_s1 <= rxd_i;
      rx_s2 <= rx_s1;

      if (rx_push) begin
        rx_mem[rx_wp] <= rx_sh;
        rx_wp         <= rx_wp + 2'd1;
      end
      if (rx_pop)
        rx_rp <= rx_rp + 2'd1;

      if (rx_push && !rx_pop)
        rx_cnt <= rx_cnt + 3'd1;
      else if (!rx_push && rx_pop)
        rx_cnt <= rx_cnt - 3'd1;

      if (rx_st == S_IDLE) begin
        if (!rx_s2) begin
          rx_st   <= S_BUSY;
          rx_tmr  <= 6'd0;
          rx_bidx <= 4'd0;
        end
      end else begin
        if (rx_tmr == 6'd63) begin
          rx_tmr  <= 6'd0;
          rx_bidx <= rx_bidx + 4'd1;
        end else begin
          rx_tmr <= rx_tmr + 6'd1;
        end

        if (rx_tmr == 6'd31) begin
          if (rx_bidx >= 4'd1 && rx_bidx <= 4'd8)
            rx_sh <= {rx_s2, rx_sh[7:1]};
          if (rx_bidx == 4'd9)
            rx_st <= S_IDLE;
        end
      end
    end
  end

endmodule
