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

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    // ---------------- Transmitter ----------------
    state_t     tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_idx;
    logic [7:0] tx_sh;
    logic       tx_start;
    logic       tx_push;
    logic       tx_pop;

    always_comb begin
        tx_start = (tx_state == S_IDLE) && !cts_i && (txcnt != 3'd0);
        tx_push  = tx_wr_i && (txcnt != 3'd4);
        tx_pop   = tx_start;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= 2'd0;
            txrp  <= 2'd0;
            txcnt <= 3'd0;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp <= txrp + 2'd1;
            end
            txcnt <= txcnt + {2'b00, tx_push} - {2'b00, tx_pop};
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= S_IDLE;
            txd_o    <= 1'b1;
            tx_cnt   <= 6'd0;
            tx_idx   <= 4'd0;
            tx_sh    <= 8'd0;
        end else begin
            case (tx_state)
                S_IDLE: begin
                    if (tx_start) begin
                        tx_state <= S_BUSY;
                        tx_sh    <= txmem[txrp];
                        txd_o    <= 1'b0;
                        tx_cnt   <= 6'd0;
                        tx_idx   <= 4'd0;
                    end
                end
                S_BUSY: begin
                    tx_cnt <= tx_cnt + 6'd1;
                    if (tx_cnt == 6'd63) begin
                        if (tx_idx == 4'd9) begin
                            tx_state <= S_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tx_idx <= tx_idx + 4'd1;
                            if (tx_idx == 4'd8)
                                txd_o <= 1'b1;
                            else
                                txd_o <= tx_sh[tx_idx[2:0]];
                        end
                    end
                end
                default: tx_state <= S_IDLE;
            endcase
        end
    end

    assign tx_full_o = (txcnt == 3'd4);

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;

    // ---------------- Receiver ----------------
    state_t     rx_state;
    logic [5:0] rx_cnt;
    logic [3:0] rx_idx;
    logic [7:0] rx_sh;
    logic       rx_push;
    logic       rx_pop;

    always_comb begin
        rx_push = (rx_state == S_BUSY) && (rx_cnt == 6'd31) && (rx_idx == 4'd9) && (rxcnt != 3'd4);
        rx_pop  = rx_rd_i && (rxcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_push) begin
                rxmem[rxwp] <= rx_sh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_push} - {2'b00, rx_pop};
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= S_IDLE;
            rx_cnt   <= 6'd0;
            rx_idx   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            case (rx_state)
                S_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= S_BUSY;
                        rx_cnt   <= 6'd0;
                        rx_idx   <= 4'd0;
                    end
                end
                S_BUSY: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        case (rx_idx)
                            4'd0: begin
                                if (rxd_i) rx_state <= S_IDLE; // false start
                            end
                            4'd1, 4'd2, 4'd3, 4'd4,
                            4'd5, 4'd6, 4'd7, 4'd8: begin
                                rx_sh <= {rxd_i, rx_sh[7:1]};
                            end
                            default: begin // stop bit sample
                                rx_state <= S_IDLE;
                            end
                        endcase
                    end else if (rx_cnt == 6'd63) begin
                        rx_idx <= rx_idx + 4'd1;
                    end
                end
                default: rx_state <= S_IDLE;
            endcase
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
