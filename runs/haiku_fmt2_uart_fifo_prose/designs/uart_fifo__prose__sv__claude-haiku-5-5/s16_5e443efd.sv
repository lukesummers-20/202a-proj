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

  typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
  typedef enum logic [0:0] {RX_IDLE, RX_ACTIVE} rx_state_t;

  // ---------------- Transmit side ----------------
  logic [7:0] tx_mem [0:3];
  logic [1:0] tx_wr_ptr;
  logic [1:0] tx_rd_ptr;
  logic [2:0] tx_count;
  tx_state_t  tx_state;
  logic [9:0] tx_sh;      // {stop, data[7:0], start}, shifted LSB first
  logic [3:0] tx_bitidx;  // 0 = start bit, 1..8 = data, 9 = stop
  logic [5:0] tx_tick;
  logic       tx_pop;
  logic       tx_push;

  assign tx_full_o = (tx_count == 3'd4);

  always_comb begin
    tx_pop  = (tx_state == TX_IDLE) && !cts_i && (tx_count != 3'd0);
    tx_push = tx_wr_i && (tx_count != 3'd4);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_wr_ptr <= 2'd0;
      tx_rd_ptr <= 2'd0;
      tx_count  <= 3'd0;
      tx_state  <= TX_IDLE;
      tx_sh     <= 10'h3FF;
      tx_bitidx <= 4'd0;
      tx_tick   <= 6'd0;
      txd_o     <= 1'b1;
    end else begin
      if (tx_push) begin
        tx_mem[tx_wr_ptr] <= tx_data_i;
        tx_wr_ptr         <= tx_wr_ptr + 2'd1;
      end

      if (tx_push && !tx_pop)
        tx_count <= tx_count + 3'd1;
      else if (!tx_push && tx_pop)
        tx_count <= tx_count - 3'd1;

      case (tx_state)
        TX_IDLE: begin
          txd_o <= 1'b1;
          if (tx_pop) begin
            tx_state  <= TX_BUSY;
            tx_sh     <= {1'b1, tx_mem[tx_rd_ptr], 1'b0};
            txd_o     <= 1'b0;
            tx_bitidx <= 4'd0;
            tx_tick   <= 6'd0;
            tx_rd_ptr <= tx_rd_ptr + 2'd1;
          end
        end
        TX_BUSY: begin
          if (tx_tick == 6'd63) begin
            tx_tick   <= 6'd0;
            tx_sh     <= {1'b1, tx_sh[9:1]};
            txd_o     <= tx_sh[1];
            tx_bitidx <= tx_bitidx + 4'd1;
            if (tx_bitidx == 4'd9)
              tx_state <= TX_IDLE;
          end else begin
            tx_tick <= tx_tick + 6'd1;
          end
        end
        default: tx_state <= TX_IDLE;
      endcase
    end
  end

  // ---------------- Receive side ----------------
  logic       rxd_q1;
  logic       rxd_q2;
  logic       rxq;
  rx_state_t  rx_state;
  logic [5:0] rx_tick;
  logic [3:0] rx_bitidx;
  logic [7:0] rx_sh;
  logic [7:0] rx_mem [0:3];
  logic [1:0] rx_wr_ptr;
  logic [1:0] rx_rd_ptr;
  logic [2:0] rx_count;
  logic       rx_push;
  logic       rx_pop;

  assign rxq = rxd_q2;

  always_comb begin
    rx_push = (rx_state == RX_ACTIVE) && (rx_tick == 6'd31) && (rx_bitidx == 4'd9)
              && rxq && (rx_count != 3'd4);
    rx_pop  = rx_rd_i && (rx_count != 3'd0);
  end

  assign rx_empty_o = (rx_count == 3'd0);
  assign rts_o      = (rx_count == 3'd4);
  assign rx_data_o  = rx_mem[rx_rd_ptr];

  always_ff @(posedge clk) begin
    if (rst) begin
      rxd_q1     <= 1'b1;
      rxd_q2     <= 1'b1;
      rx_state   <= RX_IDLE;
      rx_tick    <= 6'd0;
      rx_bitidx  <= 4'd0;
      rx_sh      <= 8'd0;
      rx_wr_ptr  <= 2'd0;
      rx_rd_ptr  <= 2'd0;
      rx_count   <= 3'd0;
    end else begin
      rxd_q1 <= rxd_i;
      rxd_q2 <= rxd_q1;

      if (rx_push) begin
        rx_mem[rx_wr_ptr] <= rx_sh;
        rx_wr_ptr         <= rx_wr_ptr + 2'd1;
      end
      if (rx_pop)
        rx_rd_ptr <= rx_rd_ptr + 2'd1;

      if (rx_push && !rx_pop)
        rx_count <= rx_count + 3'd1;
      else if (!rx_push && rx_pop)
        rx_count <= rx_count - 3'd1;

      case (rx_state)
        RX_IDLE: begin
          if (!rxq) begin
            rx_state  <= RX_ACTIVE;
            rx_tick   <= 6'd0;
            rx_bitidx <= 4'd0;
          end
        end
        RX_ACTIVE: begin
          if (rx_tick == 6'd63) begin
            rx_tick   <= 6'd0;
            rx_bitidx <= rx_bitidx + 4'd1;
          end else begin
            rx_tick <= rx_tick + 6'd1;
          end

          if (rx_tick == 6'd31) begin
            if (rx_bitidx == 4'd0) begin
              // start bit middle: abort if line went high (glitch)
              if (rxq)
                rx_state <= RX_IDLE;
            end else if (rx_bitidx <= 4'd8) begin
              rx_sh <= {rxq, rx_sh[7:1]};
            end else begin
              // stop bit middle
              rx_state <= RX_IDLE;
            end
          end
        end
        default: rx_state <= RX_IDLE;
      endcase
    end
  end

endmodule
