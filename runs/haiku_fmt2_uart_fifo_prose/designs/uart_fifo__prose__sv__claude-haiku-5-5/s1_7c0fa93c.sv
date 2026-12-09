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

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    state_t     txst;
    logic [5:0] txbit;
    logic [3:0] txidx;
    logic [7:0] txsh;
    logic       tx_push, tx_start;

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    state_t     rxst;
    logic [5:0] rxbit;
    logic [3:0] rxidx;
    logic [7:0] rxsh;
    logic       rxd_q, rxd_s;
    logic       rx_push_ok, rx_pop;

    assign tx_push    = tx_wr_i && (txcnt != 3'd4);
    assign tx_start   = (txst == S_IDLE) && !cts_i && (txcnt != 3'd0);
    assign rx_push_ok = (rxst == S_BUSY) && (rxbit == 6'd31) && (rxidx == 4'd9)
                        && rxd_s && (rxcnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rxcnt != 3'd0);

    assign tx_full_o  = (txcnt == 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txst    <= S_IDLE;
            txbit   <= 6'd0;
            txidx   <= 4'd0;
            txsh    <= 8'd0;
            txd_o   <= 1'b1;

            rxwp    <= 2'd0;
            rxrp    <= 2'd0;
            rxcnt   <= 3'd0;
            rxst    <= S_IDLE;
            rxbit   <= 6'd0;
            rxidx   <= 4'd0;
            rxsh    <= 8'd0;
            rxd_q   <= 1'b1;
            rxd_s   <= 1'b1;
        end else begin
            // ---- transmitter ----
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end

            if (tx_start) begin
                txrp  <= txrp + 2'd1;
                txst  <= S_BUSY;
                txd_o <= 1'b0;
                txbit <= 6'd0;
                txidx <= 4'd0;
                txsh  <= txmem[txrp];
            end else if (txst == S_BUSY) begin
                if (txbit == 6'd63) begin
                    txbit <= 6'd0;
                    txidx <= txidx + 4'd1;
                    if (txidx == 4'd9) begin
                        txst  <= S_IDLE;
                        txd_o <= 1'b1;
                    end else if (txidx == 4'd8) begin
                        txd_o <= 1'b1;          // stop bit
                    end else begin
                        txd_o <= txsh[txidx];   // data bit txidx
                    end
                end else begin
                    txbit <= txbit + 6'd1;
                end
            end

            if (tx_push && !tx_start)
                txcnt <= txcnt + 3'd1;
            else if (!tx_push && tx_start)
                txcnt <= txcnt - 3'd1;

            // ---- receiver input synchroniser ----
            rxd_q <= rxd_i;
            rxd_s <= rxd_q;

            // ---- receiver ----
            if (rxst == S_IDLE) begin
                if (!rxd_s) begin
                    rxst  <= S_BUSY;
                    rxbit <= 6'd0;
                    rxidx <= 4'd0;
                end
            end else begin
                if (rxbit == 6'd31) begin
                    if (rxidx >= 4'd1 && rxidx <= 4'd8)
                        rxsh <= {rxd_s, rxsh[7:1]};
                    if (rxidx == 4'd9)
                        rxst <= S_IDLE;
                end
                if (rxbit == 6'd63) begin
                    rxbit <= 6'd0;
                    rxidx <= rxidx + 4'd1;
                end else begin
                    rxbit <= rxbit + 6'd1;
                end
            end

            if (rx_push_ok) begin
                rxmem[rxwp] <= rxsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop)
                rxrp <= rxrp + 2'd1;

            if (rx_push_ok && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_push_ok && rx_pop)
                rxcnt <= rxcnt - 3'd1;
        end
    end

endmodule
