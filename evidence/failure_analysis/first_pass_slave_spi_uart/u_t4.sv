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

    // ------------------------------------------------------------------
    // Transmit FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    // ------------------------------------------------------------------
    // Transmitter state
    // ------------------------------------------------------------------
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_idx;
    logic [7:0] tx_cur;
    logic       tx_start;

    assign tx_start = !tx_busy && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= 2'd0;
            txrp  <= 2'd0;
            txcnt <= 3'd0;
        end else begin
            if (tx_wr_i) begin
                txmem[txwp] <= tx_data_i;
                txwp <= txwp + 2'd1;
            end
            if (tx_start)
                txrp <= txrp + 2'd1;
            if (tx_wr_i && !tx_start)
                txcnt <= txcnt + 3'd1;
            else if (tx_start && !tx_wr_i)
                txcnt <= txcnt - 3'd1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy <= 1'b0;
            tx_cnt  <= 6'd0;
            tx_idx  <= 4'd0;
            tx_cur  <= 8'd0;
        end else if (tx_start) begin
            tx_busy <= 1'b1;
            tx_cnt  <= 6'd0;
            tx_idx  <= 4'd0;
            tx_cur  <= txmem[txrp];
        end else if (tx_busy) begin
            if (tx_cnt == 6'd63) begin
                tx_cnt <= 6'd0;
                if (tx_idx == 4'd9)
                    tx_busy <= 1'b0;
                else
                    tx_idx <= tx_idx + 4'd1;
            end else begin
                tx_cnt <= tx_cnt + 6'd1;
            end
        end
    end

    always_comb begin
        if (!tx_busy)
            txd_o = 1'b1;
        else if (tx_idx == 4'd0)
            txd_o = 1'b0;
        else if (tx_idx <= 4'd8)
            txd_o = tx_cur[tx_idx - 4'd1];
        else
            txd_o = 1'b1;
    end

    always_comb begin
        tx_full_o = (txcnt == 3'd4);
    end

    // ------------------------------------------------------------------
    // Receiver
    // ------------------------------------------------------------------
    logic rxs1, rxs;          // synchronized rxd
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_idx;
    logic [7:0] rx_sh;
    logic       rx_push;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs  <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;
        end
    end

    assign rx_push = rx_busy && (rx_cnt == 6'd31) && (rx_idx == 4'd9);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_idx  <= 4'd0;
            rx_sh   <= 8'd0;
        end else if (!rx_busy) begin
            if (!rxs) begin
                rx_busy <= 1'b1;
                rx_cnt  <= 6'd0;
                rx_idx  <= 4'd0;
            end
        end else begin
            if (rx_cnt == 6'd31 && rx_idx >= 4'd1 && rx_idx <= 4'd8)
                rx_sh[rx_idx - 4'd1] <= rxs;
            if (rx_cnt == 6'd63 || (rx_cnt == 6'd31 && rx_idx == 4'd9)) begin
                rx_cnt <= 6'd0;
                if (rx_idx == 4'd9)
                    rx_busy <= 1'b0;
                else
                    rx_idx <= rx_idx + 4'd1;
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rx_store;

    assign rx_store = rx_push && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_store) begin
                rxmem[rxwp] <= rx_sh;
                rxwp <= rxwp + 2'd1;
            end
            if (rx_rd_i)
                rxrp <= rxrp + 2'd1;
            if (rx_store && !rx_rd_i)
                rxcnt <= rxcnt + 3'd1;
            else if (rx_rd_i && !rx_store)
                rxcnt <= rxcnt - 3'd1;
        end
    end

    always_comb begin
        rx_data_o  = rxmem[rxrp];
        rx_empty_o = (rxcnt == 3'd0);
        rts_o      = (rxcnt == 3'd4);
    end

endmodule
