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

  typedef enum logic [0:0] {T_IDLE, T_BUSY} tstate_t;
  typedef enum logic [0:0] {R_IDLE, R_BUSY} rstate_t;

  tstate_t tst;
  rstate_t rxst;

  // Transmit side
  logic [7:0] txmem [4];
  logic [1:0] txwp, txrp;
  logic [2:0] txcnt;
  logic [5:0] ttick;
  logic [3:0] tbit;
  logic [7:0] tsh;
  logic       tx_start;
  logic       tx_wr_en;

  // Receive side
  logic [7:0] rxmem [4];
  logic [1:0] rxwp, rxrp;
  logic [2:0] rxcnt;
  logic [5:0] rtick;
  logic [3:0] rbit;
  logic [7:0] rsh;
  logic       rx_sample;
  logic       rx_push;
  logic       rx_pop;

  assign tx_full_o  = (txcnt == 3'd4);
  assign rts_o      = (rxcnt == 3'd4);
  assign rx_empty_o = (rxcnt == 3'd0);
  assign rx_data_o  = rxmem[rxrp];

  assign tx_start  = (tst == T_IDLE) && (txcnt != 3'd0) && !cts_i;
  assign tx_wr_en  = tx_wr_i && (txcnt != 3'd4);

  assign rx_sample = (rxst == R_BUSY) && (rtick == 6'd31);
  assign rx_push   = rx_sample && (rbit == 4'd9) && (rxcnt != 3'd4);
  assign rx_pop    = rx_rd_i && (rxcnt != 3'd0);

  always_ff @(posedge clk) begin
    if (rst) begin
      tst    <= T_IDLE;
      txwp   <= '0;
      txrp   <= '0;
      txcnt  <= '0;
      txd_o  <= 1'b1;
      ttick  <= '0;
      tbit   <= '0;
      tsh    <= '0;
      rxst   <= R_IDLE;
      rxwp   <= '0;
      rxrp   <= '0;
      rxcnt  <= '0;
      rtick  <= '0;
      rbit   <= '0;
      rsh    <= '0;
    end else begin
      // ---------------- Transmit FIFO ----------------
      if (tx_wr_en) begin
        txmem[txwp] <= tx_data_i;
        txwp        <= txwp + 2'd1;
      end
      if (tx_start) begin
        txrp <= txrp + 2'd1;
      end
      txcnt <= txcnt + {2'b00, tx_wr_en} - {2'b00, tx_start};

      // ---------------- Transmitter ----------------
      case (tst)
        T_IDLE: begin
          if (tx_start) begin
            tst   <= T_BUSY;
            txd_o <= 1'b0;
            tsh   <= txmem[txrp];
            ttick <= '0;
            tbit  <= '0;
          end
        end
        T_BUSY: begin
          if (ttick == 6'd63) begin
            ttick <= '0;
            if (tbit == 4'd9) begin
              tst <= T_IDLE;             // stop bit finished, txd_o already 1
            end else begin
              tbit <= tbit + 4'd1;
              if (tbit == 4'd8) begin
                txd_o <= 1'b1;           // stop bit
              end else begin
                txd_o <= tsh[0];
                tsh   <= {1'b0, tsh[7:1]};
              end
            end
          end else begin
            ttick <= ttick + 6'd1;
          end
        end
        default: tst <= T_IDLE;
      endcase

      // ---------------- Receive FIFO ----------------
      if (rx_push) begin
        rxmem[rxwp] <= rsh;
        rxwp        <= rxwp + 2'd1;
      end
      if (rx_pop) begin
        rxrp <= rxrp + 2'd1;
      end
      rxcnt <= rxcnt + {2'b00, rx_push} - {2'b00, rx_pop};

      // ---------------- Receiver ----------------
      case (rxst)
        R_IDLE: begin
          if (!rxd_i) begin
            rxst  <= R_BUSY;
            rtick <= '0;
            rbit  <= '0;
          end
        end
        R_BUSY: begin
          if (rx_sample) begin
            if (rbit == 4'd9) begin
              rxst <= R_IDLE;            // stop bit sampled, frame done
            end else if (rbit != 4'd0) begin
              rsh <= {rxd_i, rsh[7:1]};  // data bits, LSB first
            end
          end
          if (rtick == 6'd63) begin
            rtick <= '0;
            rbit  <= rbit + 4'd1;
          end else begin
            rtick <= rtick + 6'd1;
          end
        end
        default: rxst <= R_IDLE;
      endcase
    end
  end

endmodule
