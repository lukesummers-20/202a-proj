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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_RUN = 1'b1} tstate_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_RUN = 1'b1} rstate_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    tstate_t    tst;
    logic [5:0] tcnt;
    logic [3:0] tidx;
    logic [9:0] tframe;
    logic       tx_pop;
    logic       tx_push;

    assign tx_full_o = (txcnt == 3'd4);
    assign txd_o     = (tst == T_RUN) ? tframe[tidx] : 1'b1;

    assign tx_push = tx_wr_i;
    assign tx_pop  = (tst == T_IDLE) && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp   <= '0;
            txrp   <= '0;
            txcnt  <= '0;
            tst    <= T_IDLE;
            tcnt   <= '0;
            tidx   <= '0;
            tframe <= 10'h3FF;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp <= txrp + 2'd1;
            end
            txcnt <= txcnt + {2'b00, tx_push} - {2'b00, tx_pop};

            if (tx_pop) begin
                tst    <= T_RUN;
                tframe <= {1'b1, txmem[txrp], 1'b0};
                tidx   <= '0;
                tcnt   <= '0;
            end else if (tst == T_RUN) begin
                if (tcnt == 6'd63) begin
                    tcnt <= '0;
                    if (tidx == 4'd9) begin
                        tst <= T_IDLE;
                    end else begin
                        tidx <= tidx + 4'd1;
                    end
                end else begin
                    tcnt <= tcnt + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    rstate_t    rst_s;
    logic [5:0] rcnt;
    logic [3:0] ridx;
    logic [7:0] rsh;
    logic       rx_done;
    logic       rx_push;
    logic       rx_pop;

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    assign rx_done = (rst_s == R_RUN) && (rcnt == 6'd31) && (ridx == 4'd9);
    assign rx_push = rx_done && (rxcnt != 3'd4);
    assign rx_pop  = rx_rd_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= '0;
            rxrp  <= '0;
            rxcnt <= '0;
            rst_s <= R_IDLE;
            rcnt  <= '0;
            ridx  <= '0;
            rsh   <= '0;
        end else begin
            if (rx_push) begin
                rxmem[rxwp] <= rsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (rst_s == R_IDLE) begin
                if (!rxd_i) begin
                    rst_s <= R_RUN;
                    rcnt  <= '0;
                    ridx  <= '0;
                end
            end else begin
                if (rcnt == 6'd63) begin
                    rcnt <= '0;
                end else begin
                    rcnt <= rcnt + 6'd1;
                end
                if (rcnt == 6'd31) begin
                    if (ridx == 4'd0) begin
                        // start bit sample: abort on false start
                        if (rxd_i) rst_s <= R_IDLE;
                    end else if (ridx <= 4'd8) begin
                        rsh <= {rxd_i, rsh[7:1]};
                    end else begin
                        // stop bit sample: frame complete
                        rst_s <= R_IDLE;
                    end
                    ridx <= ridx + 4'd1;
                end
            end
        end
    end

endmodule
