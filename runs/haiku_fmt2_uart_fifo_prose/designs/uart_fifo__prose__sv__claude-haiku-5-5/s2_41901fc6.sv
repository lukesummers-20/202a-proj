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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tstate_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rstate_t;

    tstate_t tst;
    rstate_t rst_state;

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp;
    logic [1:0] txrp;
    logic [2:0] txcnt;
    logic       tx_push;
    logic       tx_start;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_push   = tx_wr_i && (txcnt != 3'd4);
    assign tx_start  = (tst == T_IDLE) && !cts_i && (txcnt != 3'd0);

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
            if (tx_start)
                txrp <= txrp + 2'd1;
            if (tx_push && !tx_start)
                txcnt <= txcnt + 3'd1;
            else if (!tx_push && tx_start)
                txcnt <= txcnt - 3'd1;
        end
    end

    // ---------------- Transmitter ----------------
    logic [5:0] tcnt;
    logic [3:0] tbit;
    logic [7:0] tsh;

    always_ff @(posedge clk) begin
        if (rst) begin
            tst    <= T_IDLE;
            txd_o  <= 1'b1;
            tcnt   <= 6'd0;
            tbit   <= 4'd0;
            tsh    <= 8'd0;
        end else begin
            case (tst)
                T_IDLE: begin
                    if (tx_start) begin
                        tst   <= T_BUSY;
                        txd_o <= 1'b0;
                        tcnt  <= 6'd0;
                        tbit  <= 4'd0;
                        tsh   <= txmem[txrp];
                    end
                end
                T_BUSY: begin
                    if (tcnt == 6'd63) begin
                        tcnt <= 6'd0;
                        if (tbit == 4'd9) begin
                            tst   <= T_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tbit <= tbit + 4'd1;
                            if (tbit == 4'd8) begin
                                txd_o <= 1'b1;
                            end else begin
                                txd_o <= tsh[0];
                                tsh   <= {1'b0, tsh[7:1]};
                            end
                        end
                    end else begin
                        tcnt <= tcnt + 6'd1;
                    end
                end
                default: tst <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receiver ----------------
    logic       rxq;
    logic [5:0] rcnt;
    logic [3:0] rbit;
    logic [7:0] rsh;
    logic       rx_push;

    always_ff @(posedge clk) begin
        if (rst) rxq <= 1'b1;
        else     rxq <= rxd_i;
    end

    assign rx_push = (rst_state == R_BUSY) && (rcnt == 6'd31) && (rbit == 4'd9) && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rst_state <= R_IDLE;
            rcnt      <= 6'd0;
            rbit      <= 4'd0;
            rsh       <= 8'd0;
        end else begin
            case (rst_state)
                R_IDLE: begin
                    if (rxq && !rxd_i) begin
                        rst_state <= R_BUSY;
                        rcnt      <= 6'd0;
                        rbit      <= 4'd0;
                    end
                end
                R_BUSY: begin
                    if (rcnt == 6'd31) begin
                        if (rbit == 4'd9) begin
                            rst_state <= R_IDLE;
                        end else if (rbit >= 4'd1) begin
                            rsh <= {rxd_i, rsh[7:1]};
                        end
                    end
                    if (rcnt == 6'd63) begin
                        rcnt <= 6'd0;
                        rbit <= rbit + 4'd1;
                    end else begin
                        rcnt <= rcnt + 6'd1;
                    end
                end
                default: rst_state <= R_IDLE;
            endcase
        end
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwp;
    logic [1:0] rxrp;
    logic [2:0] rxcnt;
    logic       rx_pop;

    assign rx_pop    = rx_rd_i && (rxcnt != 3'd0);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o     = (rxcnt == 3'd4);
    assign rx_data_o = rxmem[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_push) begin
                rxmem[rxwp] <= rsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop)
                rxrp <= rxrp + 2'd1;
            if (rx_push && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_push && rx_pop)
                rxcnt <= rxcnt - 3'd1;
        end
    end

endmodule
