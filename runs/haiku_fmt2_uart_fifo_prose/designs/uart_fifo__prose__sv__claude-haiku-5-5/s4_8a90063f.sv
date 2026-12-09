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

    typedef enum logic [1:0] {IDLE = 2'd0, BUSY = 2'd1} state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    state_t     txst;
    logic [5:0] txcyc;
    logic [3:0] txbi;
    logic [9:0] txsh;
    logic       tx_push, tx_pop;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_push   = tx_wr_i && !tx_full_o;
    assign tx_pop    = (txst == IDLE) && !cts_i && (txcnt != 3'd0);
    assign txd_o     = (txst == BUSY) ? txsh[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= 2'd0;
            txrp  <= 2'd0;
            txcnt <= 3'd0;
            txst  <= IDLE;
            txcyc <= 6'd0;
            txbi  <= 4'd0;
            txsh  <= 10'h3FF;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp  <= txrp + 2'd1;
                txsh  <= {1'b1, txmem[txrp], 1'b0};
                txst  <= BUSY;
                txcyc <= 6'd0;
                txbi  <= 4'd0;
            end else if (txst == BUSY) begin
                txcyc <= txcyc + 6'd1;
                if (txcyc == 6'd63) begin
                    if (txbi == 4'd9) begin
                        txst <= IDLE;
                    end else begin
                        txbi <= txbi + 4'd1;
                        txsh <= {1'b1, txsh[9:1]};
                    end
                end
            end
            if (tx_push && !tx_pop)
                txcnt <= txcnt + 3'd1;
            else if (!tx_push && tx_pop)
                txcnt <= txcnt - 3'd1;
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs;
    state_t     rxst;
    logic [5:0] rxcyc;
    logic [3:0] rxbi;
    logic [7:0] rsh;
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rx_push, rx_pop;

    assign rx_pop    = rx_rd_i && (rxcnt != 3'd0);
    assign rx_push   = (rxst == BUSY) && (rxcyc == 6'd31) && (rxbi == 4'd9) &&
                       rxs && (rxcnt != 3'd4);
    assign rx_data_o = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o     = (rxcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1  <= 1'b1;
            rxs   <= 1'b1;
        end else begin
            rxs1  <= rxd_i;
            rxs   <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxst  <= IDLE;
            rxcyc <= 6'd0;
            rxbi  <= 4'd0;
            rsh   <= 8'd0;
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_push) begin
                rxmem[rxwp] <= rsh;
                rxwp <= rxwp + 2'd1;
            end
            if (rx_pop)
                rxrp <= rxrp + 2'd1;

            if (rx_push && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_push && rx_pop)
                rxcnt <= rxcnt - 3'd1;

            case (rxst)
                IDLE: begin
                    if (!rxs) begin
                        rxst  <= BUSY;
                        rxcyc <= 6'd0;
                        rxbi  <= 4'd0;
                    end
                end
                BUSY: begin
                    rxcyc <= rxcyc + 6'd1;
                    if (rxcyc == 6'd31) begin
                        if (rxbi == 4'd0) begin
                            if (rxs)
                                rxst <= IDLE;      // false start
                        end else if (rxbi <= 4'd8) begin
                            rsh <= {rxs, rsh[7:1]};
                        end else begin
                            // stop bit sampled (bi == 9)
                            rxst <= IDLE;
                        end
                    end
                    if (rxcyc == 6'd63 && rxbi != 4'd9) begin
                        rxbi <= rxbi + 4'd1;
                    end
                end
                default: rxst <= IDLE;
            endcase
        end
    end

endmodule
