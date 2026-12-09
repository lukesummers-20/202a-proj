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

  // ---------------- Transmit side ----------------
  logic [7:0] txmem [4];
  logic [1:0] txwr, txrd;
  logic [2:0] txcnt;
  logic       tx_push, tx_pop;
  st_t        txst;
  logic [5:0] txc;
  logic [3:0] txbit;
  logic [7:0] txsh;

  assign tx_full_o = (txcnt == 3'd4);
  assign tx_push   = tx_wr_i;
  assign tx_pop    = (txst == S_IDLE) && !cts_i && (txcnt != 3'd0);

  always_ff @(posedge clk) begin
    if (rst) begin
      txwr   <= 2'd0;
      txrd   <= 2'd0;
      txcnt  <= 3'd0;
      txst   <= S_IDLE;
      txc    <= 6'd0;
      txbit  <= 4'd0;
      txsh   <= 8'd0;
      txd_o  <= 1'b1;
    end else begin
      if (tx_push) begin
        txmem[txwr] <= tx_data_i;
        txwr        <= txwr + 2'd1;
      end
      if (tx_pop) txrd <= txrd + 2'd1;
      txcnt <= txcnt + {2'b0, tx_push} - {2'b0, tx_pop};

      if (txst == S_IDLE) begin
        if (tx_pop) begin
          txst  <= S_BUSY;
          txc   <= 6'd0;
          txbit <= 4'd0;
          txsh  <= txmem[txrd];
          txd_o <= 1'b0;          // start bit
        end
      end else begin
        if (txc == 6'd63) begin
          txc <= 6'd0;
          if (txbit == 4'd9) begin
            txst  <= S_IDLE;
            txd_o <= 1'b1;        // idle after stop bit
          end else begin
            txbit <= txbit + 4'd1;
            if (txbit < 4'd8) begin
              txd_o <= txsh[0];
              txsh  <= txsh >> 1;
            end else begin
              txd_o <= 1'b1;      // stop bit
            end
          end
        end else begin
          txc <= txc + 6'd1;
        end
      end
    end
  end

  // ---------------- Receive side ----------------
  logic [7:0] rxmem [4];
  logic [1:0] rxwr, rxrd;
  logic [2:0] rxcnt;
  logic       rx_push, rx_pop;
  st_t        rxst;
  logic [5:0] rxc;
  logic [3:0] rxbit;
  logic [7:0] rxsh;

  assign rx_push   = (rxst == S_BUSY) && (rxc == 6'd31) && (rxbit == 4'd9) && (rxcnt != 3'd4);
  assign rx_pop    = rx_rd_i;
  assign rx_empty_o = (rxcnt == 3'd0);
  assign rts_o      = (rxcnt == 3'd4);
  assign rx_data_o  = rxmem[rxrd];

  always_ff @(posedge clk) begin
    if (rst) begin
      rxwr   <= 2'd0;
      rxrd   <= 2'd0;
      rxcnt  <= 3'd0;
      rxst   <= S_IDLE;
      rxc    <= 6'd0;
      rxbit  <= 4'd0;
      rxsh   <= 8'd0;
    end else begin
      if (rx_push) begin
        rxmem[rxwr] <= rxsh;
        rxwr        <= rxwr + 2'd1;
      end
      if (rx_pop) rxrd <= rxrd + 2'd1;
      rxcnt <= rxcnt + {2'b0, rx_push} - {2'b0, rx_pop};

      if (rxst == S_IDLE) begin
        if (!rxd_i) begin
          rxst  <= S_BUSY;
          rxc   <= 6'd0;
          rxbit <= 4'd0;
        end
      end else begin
        rxc <= rxc + 6'd1;
        if (rxc == 6'd31) begin
          if (rxbit >= 4'd1 && rxbit <= 4'd8)
            rxsh <= {rxd_i, rxsh[7:1]};
          else if (rxbit == 4'd9)
            rxst <= S_IDLE;
        end
        if (rxc == 6'd63)
          rxbit <= rxbit + 4'd1;
      end
    end
  end

endmodule
