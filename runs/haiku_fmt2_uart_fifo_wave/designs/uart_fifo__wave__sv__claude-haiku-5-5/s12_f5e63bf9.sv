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

    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;

    // Transmit side
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       tx_busy;
    logic [5:0] tcnt;
    logic [3:0] tbit;
    logic [9:0] tsh;

    // Receive side
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [2:0] rx_bit;
    logic [7:0] rx_sh;

    logic tx_pop;
    logic tx_wr_ok;
    logic rx_push;
    logic rx_pop;

    assign tx_full_o  = (txcnt == 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    always_comb begin
        tx_pop    = !tx_busy && !cts_i && (txcnt != 3'd0);
        tx_wr_ok  = tx_wr_i && (txcnt != 3'd4);
        rx_push   = (rx_state == RX_STOP) && (rx_cnt == 6'd63) && (rxcnt != 3'd4);
        rx_pop    = rx_rd_i && (rxcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp     <= '0;
            txrp     <= '0;
            txcnt    <= '0;
            tx_busy  <= 1'b0;
            tcnt     <= '0;
            tbit     <= '0;
            tsh      <= '0;
            txd_o    <= 1'b1;
            rxwp     <= '0;
            rxrp     <= '0;
            rxcnt    <= '0;
            rx_state <= RX_IDLE;
            rx_cnt   <= '0;
            rx_bit   <= '0;
            rx_sh    <= '0;
        end else begin
            // ---------------- transmit FIFO ----------------
            if (tx_wr_ok) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp <= txrp + 2'd1;
            end
            if (tx_wr_ok && !tx_pop)
                txcnt <= txcnt + 3'd1;
            else if (tx_pop && !tx_wr_ok)
                txcnt <= txcnt - 3'd1;

            // ---------------- transmitter ----------------
            if (tx_pop) begin
                tx_busy <= 1'b1;
                tsh     <= {1'b1, txmem[txrp], 1'b0};
                txd_o   <= 1'b0;
                tcnt    <= '0;
                tbit    <= '0;
            end else if (tx_busy) begin
                if (tcnt == 6'd63) begin
                    tcnt <= '0;
                    if (tbit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tbit  <= tbit + 4'd1;
                        tsh   <= {1'b1, tsh[9:1]};
                        txd_o <= tsh[1];
                    end
                end else begin
                    tcnt <= tcnt + 6'd1;
                end
            end

            // ---------------- receive FIFO ----------------
            if (rx_push) begin
                rxmem[rxwp] <= rx_sh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            if (rx_push && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (rx_pop && !rx_push)
                rxcnt <= rxcnt - 3'd1;

            // ---------------- receiver ----------------
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= RX_START;
                        rx_cnt   <= '0;
                    end
                end
                RX_START: begin
                    if (rx_cnt == 6'd31) begin
                        if (!rxd_i) begin
                            rx_state <= RX_DATA;
                            rx_cnt   <= '0;
                            rx_bit   <= '0;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt <= '0;
                        rx_sh  <= {rxd_i, rx_sh[7:1]};
                        rx_bit <= rx_bit + 3'd1;
                        if (rx_bit == 3'd7)
                            rx_state <= RX_STOP;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_cnt == 6'd63) begin
                        rx_state <= RX_IDLE;
                        rx_cnt   <= '0;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
