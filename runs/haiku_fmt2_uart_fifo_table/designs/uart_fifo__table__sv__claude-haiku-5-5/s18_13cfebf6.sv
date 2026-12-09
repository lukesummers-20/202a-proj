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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txm [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    tx_state_t  tst;
    logic [3:0] txbit;
    logic [5:0] txcyc;
    logic [7:0] txsh;
    logic       txd_r;

    logic pop_tx;
    assign pop_tx    = (tst == T_IDLE) && !cts_i && (txcnt != 3'd0);
    assign tx_full_o = (txcnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= 2'd0;
            txrp  <= 2'd0;
            txcnt <= 3'd0;
            tst   <= T_IDLE;
            txbit <= 4'd0;
            txcyc <= 6'd0;
            txsh  <= 8'd0;
            txd_r <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txm[txwp] <= tx_data_i;
                txwp      <= txwp + 2'd1;
            end
            if (pop_tx) begin
                txrp <= txrp + 2'd1;
            end
            txcnt <= txcnt + {2'b00, tx_wr_i} - {2'b00, pop_tx};

            case (tst)
                T_IDLE: begin
                    txd_r <= 1'b1;
                    if (pop_tx) begin
                        tst   <= T_BUSY;
                        txd_r <= 1'b0;          // start bit
                        txbit <= 4'd0;
                        txcyc <= 6'd0;
                        txsh  <= txm[txrp];
                    end
                end
                T_BUSY: begin
                    if (txcyc == 6'd63) begin
                        txcyc <= 6'd0;
                        if (txbit == 4'd9) begin
                            tst   <= T_IDLE;
                            txd_r <= 1'b1;      // stop bit finished, line idle
                        end else begin
                            txbit <= txbit + 4'd1;
                            if (txbit == 4'd8) begin
                                txd_r <= 1'b1;  // stop bit
                            end else begin
                                txd_r <= txsh[0];
                                txsh  <= txsh >> 1;
                            end
                        end
                    end else begin
                        txcyc <= txcyc + 6'd1;
                    end
                end
                default: tst <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs2;
    logic [7:0] rxm [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    rx_state_t  rxst;
    logic [3:0] rxbit;
    logic [5:0] rxcyc;
    logic [7:0] rxsh;

    logic rx_done;
    logic push_rx;

    assign rx_done    = (rxst == R_BUSY) && (rxbit == 4'd9) && (rxcyc == 6'd31);
    assign push_rx    = rx_done && (rxcnt < 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxm[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1  <= 1'b1;
            rxs2  <= 1'b1;
        end else begin
            rxs1  <= rxd_i;
            rxs2  <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
            rxst  <= R_IDLE;
            rxbit <= 4'd0;
            rxcyc <= 6'd0;
            rxsh  <= 8'd0;
        end else begin
            if (push_rx) begin
                rxm[rxwp] <= rxsh;
                rxwp      <= rxwp + 2'd1;
            end
            if (rx_rd_i) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, push_rx} - {2'b00, rx_rd_i};

            case (rxst)
                R_IDLE: begin
                    rxcyc <= 6'd0;
                    rxbit <= 4'd0;
                    if (!rxs2) begin
                        rxst <= R_BUSY;   // falling edge: start bit
                    end
                end
                R_BUSY: begin
                    if (rx_done) begin
                        rxst  <= R_IDLE;
                        rxcyc <= 6'd0;
                        rxbit <= 4'd0;
                    end else if (rxcyc == 6'd63) begin
                        rxcyc <= 6'd0;
                        rxbit <= rxbit + 4'd1;
                    end else begin
                        rxcyc <= rxcyc + 6'd1;
                        if (rxcyc == 6'd31) begin
                            if (rxbit >= 4'd1 && rxbit <= 4'd8) begin
                                rxsh <= {rxs2, rxsh[7:1]};
                            end
                        end
                    end
                end
                default: rxst <= R_IDLE;
            endcase
        end
    end

endmodule
