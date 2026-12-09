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
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tmem [0:3];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    tx_state_t  tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    logic tx_push, tx_pop;

    assign tx_full_o = (tcnt == 3'd4);
    assign tx_push   = tx_wr_i && (tcnt != 3'd4);
    assign tx_pop    = (tx_state == TX_IDLE) && !cts_i && (tcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            twp      <= 2'd0;
            trp      <= 2'd0;
            tcnt     <= 3'd0;
            tx_state <= TX_IDLE;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                tmem[twp] <= tx_data_i;
                twp       <= twp + 2'd1;
            end
            if (tx_pop) begin
                trp <= trp + 2'd1;
            end
            tcnt <= tcnt + {2'd0, tx_push} - {2'd0, tx_pop};

            if (tx_state == TX_IDLE) begin
                if (tx_pop) begin
                    tx_state <= TX_BUSY;
                    tx_sh    <= tmem[trp];
                    tx_cnt   <= 6'd0;
                    tx_bit   <= 4'd0;
                    txd_o    <= 1'b0;   // start bit
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    case (tx_bit)
                        4'd0, 4'd1, 4'd2, 4'd3,
                        4'd4, 4'd5, 4'd6, 4'd7: begin
                            // next data bit is tx_sh[0]
                            txd_o  <= tx_sh[0];
                            tx_sh  <= {1'b0, tx_sh[7:1]};
                            tx_bit <= tx_bit + 4'd1;
                        end
                        4'd8: begin
                            txd_o  <= 1'b1;  // stop bit
                            tx_bit <= 4'd9;
                        end
                        default: begin
                            txd_o    <= 1'b1;
                            tx_state <= TX_IDLE;
                        end
                    endcase
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    assign txd_o = txd_o_dummy_unused;

    // ---------------- Receive side ----------------
    logic       rxd_q1, rxd_s;
    logic [7:0] rmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    assign rx_push    = (rx_state == RX_BUSY) && (rx_cnt == 6'd31) &&
                        (rx_bit == 4'd9) && rxd_s && (rcnt != 3'd4);
    assign rx_data_o  = rmem[rrp];
    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_q1   <= 1'b1;
            rxd_s    <= 1'b1;
            rwp      <= 2'd0;
            rrp      <= 2'd0;
            rcnt     <= 3'd0;
            rx_state <= RX_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            rxd_q1 <= rxd_i;
            rxd_s  <= rxd_q1;

            if (rx_push) begin
                rmem[rwp] <= rx_sh;
                rwp       <= rwp + 2'd1;
            end
            if (rx_rd_i && (rcnt != 3'd0)) begin
                rrp <= rrp + 2'd1;
            end
            rcnt <= rcnt + {2'd0, rx_push} - {2'd0, (rx_rd_i && (rcnt != 3'd0))};

            if (rx_state == RX_IDLE) begin
                if (!rxd_s) begin
                    rx_state <= RX_BUSY;
                    rx_cnt   <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        if (rxd_s) rx_state <= RX_IDLE;  // false start
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_s, rx_sh[7:1]};
                    end
                end
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                    if (rx_bit == 4'd9) rx_state <= RX_IDLE;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end
            end
        end
    end

endmodule
