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

  typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} st_t;

  st_t tx_st;
  st_t rx_st;

  // ---------------- Transmit FIFO ----------------
  logic [7:0] txmem [4];
  logic [1:0] txwp;
  logic [1:0] txrp;
  logic [2:0] txcnt;
  logic       tx_push;
  logic       tx_pop;

  assign tx_push   = tx_wr_i && (txcnt != 3'd4);
  assign tx_pop    = (tx_st == S_IDLE) && !cts_i && (txcnt != 3'd0);
  assign tx_full_o = (txcnt == 3'd4);

  always_ff @(posedge clk) begin
    if (tx_push) begin
      txmem[txwp] <= tx_data_i;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      txwp  <= 2'd0;
      txrp  <= 2'd0;
      txcnt <= 3'd0;
    end else begin
      if (tx_push) txwp <= txwp + 2'd1;
      if (tx_pop)  txrp <= txrp + 2'd1;
      if (tx_push && !tx_pop)
        txcnt <= txcnt + 3'd1;
      else if (!tx_push && tx_pop)
        txcnt <= txcnt - 3'd1;
    end
  end

  // ---------------- Transmitter ----------------
  logic [5:0] tcnt;
  logic [3:0] tbit;
  logic [7:0] tsh;

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_st <= S_IDLE;
      tcnt  <= 6'd0;
      tbit  <= 4'd0;
      tsh   <= 8'd0;
      txd_o <= 1'b1;
    end else begin
      case (tx_st)
        S_IDLE: begin
          txd_o <= 1'b1;
          if (tx_pop) begin
            tx_st <= S_BUSY;
            tsh   <= txmem[txrp];
            txd_o <= 1'b0;
            tcnt  <= 6'd0;
            tbit  <= 4'd0;
          end
        end
        S_BUSY: begin
          if (tcnt == 6'd63) begin
            tcnt <= 6'd0;
            if (tbit == 4'd9) begin
              tx_st <= S_IDLE;
              txd_o <= 1'b1;
            end else begin
              tbit  <= tbit + 4'd1;
              txd_o <= (tbit < 4'd8) ? tsh[tbit[2:0]] : 1'b1;
            end
          end else begin
            tcnt <= tcnt + 6'd1;
          end
        end
        default: tx_st <= S_IDLE;
      endcase
    end
  end

  // ---------------- Receive FIFO ----------------
  logic [7:0] rxmem [4];
  logic [1:0] rxwp;
  logic [1:0] rxrp;
  logic [2:0] rxcnt;
  logic       rx_push;
  logic       rx_pop;

  assign rx_pop     = rx_rd_i && (rxcnt != 3'd0);
  assign rx_empty_o = (rxcnt == 3'd0);
  assign rx_data_o  = rxmem[rxrp];
  assign rts_o      = (rxcnt == 3'd4);

  logic [5:0] rcnt;
  logic [3:0] rbit;
  logic [7:0] rsh;

  assign rx_push = (rx_st == S_BUSY) && (rcnt == 6'd31) && (rbit == 4'd9) && (rxcnt != 3'd4);

  always_ff @(posedge clk) begin
    if (rx_push) begin
      rxmem[rxwp] <= rsh;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      rxwp  <= 2'd0;
      rxrp  <= 2'd0;
      rxcnt <= 3'd0;
    end else begin
      if (rx_push) rxwp <= rxwp + 2'd1;
      if (rx_pop)  rxrp <= rxrp + 2'd1;
      if (rx_push && !rx_pop)
        rxcnt <= rxcnt + 3'd1;
      else if (!rx_push && rx_pop)
        rxcnt <= rxcnt - 3'd1;
    end
  end

  // Receiver state machine: samples at mid-bit (count 31 from detection)
  always_ff @(posedge clk) begin
    if (rst) begin
      rx_st <= S_IDLE;
      rcnt  <= 6'd0;
      rbit  <= 4'd0;
      rsh   <= 8'd0;
    end else begin
      case (rx_st)
        S_IDLE: begin
          if (!rxd_i) begin
            rx_st <= S_BUSY;
            rcnt  <= 6'd0;
            rbit  <= 4'd0;
          end
        end
        S_BUSY: begin
          rcnt <= rcnt + 6'd1;
          if (rcnt == 6'd31) begin
            if (rbit >= 4'd1 && rbit <= 4'd8)
              rsh <= {rxd_i, rsh[7:1]};
            if (rbit == 4'd9)
              rx_st <= S_IDLE;
          end
          if (rcnt == 6'd63)
            rbit <= rbit + 4'd1;
        end
        default: rx_st <= S_IDLE;
      endcase
    end
  end

endmodule
