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

  typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
  typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_ACTIVE = 1'b1} rx_state_t;

  // ---------------- Transmit side ----------------
  logic [7:0] txmem [0:3];
  logic [1:0] tx_wp, tx_rp;
  logic [2:0] tx_cnt;
  tx_state_t  tx_state;
  logic [5:0] tx_bcnt;
  logic [3:0] tx_bi;
  logic [7:0] tx_sh;
  logic       tx_pop;

  assign tx_full_o = (tx_cnt == 3'd4);
  assign tx_pop    = (tx_state == TX_IDLE) && !cts_i && (tx_cnt != 3'd0);

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_wp    <= 2'd0;
      tx_rp    <= 2'd0;
      tx_cnt   <= 3'd0;
      tx_state <= TX_IDLE;
      tx_bcnt  <= 6'd0;
      tx_bi    <= 4'd0;
      tx_sh    <= 8'd0;
      txd_o    <= 1'b1;
    end else begin
      if (tx_wr_i) begin
        txmem[tx_wp] <= tx_data_i;
        tx_wp <= tx_wp + 2'd1;
      end
      if (tx_pop) tx_rp <= tx_rp + 2'd1;
      tx_cnt <= tx_cnt + {2'd0, tx_wr_i} - {2'd0, tx_pop};

      if (tx_state == TX_IDLE) begin
        txd_o <= 1'b1;
        if (tx_pop) begin
          tx_state <= TX_BUSY;
          tx_sh    <= txmem[tx_rp];
          txd_o    <= 1'b0;
          tx_bi    <= 4'd0;
          tx_bcnt  <= 6'd0;
        end
      end else begin
        if (tx_bcnt == 6'd63) begin
          tx_bcnt <= 6'd0;
          if (tx_bi == 4'd9) begin
            tx_state <= TX_IDLE;
            txd_o    <= 1'b1;
          end else begin
            tx_bi <= tx_bi + 4'd1;
            if (tx_bi + 4'd1 == 4'd9)
              txd_o <= 1'b1;
            else
              txd_o <= tx_sh[tx_bi];
          end
        end else begin
          tx_bcnt <= tx_bcnt + 6'd1;
        end
      end
    end
  end

  // ---------------- Receive side ----------------
  logic       rxd_s1, rxd_s;
  logic [7:0] rxmem [0:3];
  logic [1:0] rx_wp, rx_rp;
  logic [2:0] rx_fcnt;
  rx_state_t  rx_state;
  logic [5:0] rx_cnt;
  logic [3:0] rx_bi;
  logic [7:0] rx_sh;
  logic       rx_samp, rx_push, rx_pop;

  assign rx_pop    = rx_rd_i;
  assign rx_samp   = (rx_state == RX_ACTIVE) && (rx_cnt == 6'd32);
  assign rx_push   = rx_samp && (rx_bi == 4'd9) && rxd_s && (rx_fcnt != 3'd4);
  assign rx_empty_o = (rx_fcnt == 3'd0);
  assign rts_o      = (rx_fcnt == 3'd4);
  assign rx_data_o  = rxmem[rx_rp];

  always_ff @(posedge clk) begin
    if (rst) begin
      rxd_s1   <= 1'b1;
      rxd_s    <= 1'b1;
      rx_wp    <= 2'd0;
      rx_rp    <= 2'd0;
      rx_fcnt  <= 3'd0;
      rx_state <= RX_IDLE;
      rx_cnt   <= 6'd0;
      rx_bi    <= 4'd0;
      rx_sh    <= 8'd0;
    end else begin
      rxd_s1 <= rxd_i;
      rxd_s  <= rxd_s1;

      if (rx_push) begin
        rxmem[rx_wp] <= rx_sh;
        rx_wp <= rx_wp + 2'd1;
      end
      if (rx_pop) rx_rp <= rx_rp + 2'd1;
      rx_fcnt <= rx_fcnt + {2'd0, rx_push} - {2'd0, rx_pop};

      if (rx_state == RX_IDLE) begin
        if (!rxd_s) begin
          rx_state <= RX_ACTIVE;
          rx_cnt   <= 6'd0;
          rx_bi    <= 4'd0;
        end
      end else begin
        rx_cnt <= rx_cnt + 6'd1;
        if (rx_samp) begin
          rx_bi <= rx_bi + 4'd1;
          if (rx_bi == 4'd0) begin
            if (rxd_s) rx_state <= RX_IDLE;   // false start
          end else if (rx_bi <= 4'd8) begin
            rx_sh <= {rxd_s, rx_sh[7:1]};
          end else begin
            rx_state <= RX_IDLE;              // stop bit sampled
          end
        end
      end
    end
  end

endmodule
