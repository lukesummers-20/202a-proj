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
    // Transmitter
    // ------------------------------------------------------------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       txbusy;
    logic [3:0] txbit;     // 0 = start, 1..8 = data, 9 = stop
    logic [5:0] txsub;     // clk cycles within current bit
    logic [7:0] txsh;

    logic can_start, tx_frame_end, tx_load, tx_wr;

    assign tx_full_o  = (txcnt == 3'd4);
    assign can_start  = !cts_i && (txcnt != 3'd0);
    assign tx_frame_end = txbusy && (txsub == 6'd63) && (txbit == 4'd9);
    assign tx_load    = can_start && (!txbusy || tx_frame_end);
    assign tx_wr      = tx_wr_i && !tx_full_o;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txbusy  <= 1'b0;
            txbit   <= 4'd0;
            txsub   <= 6'd0;
            txsh    <= 8'd0;
            txd_o   <= 1'b1;
        end else begin
            if (tx_wr) begin
                txmem[txwp] <= tx_data_i;
                txwp <= txwp + 2'd1;
            end
            if (tx_load)
                txrp <= txrp + 2'd1;

            txcnt <= txcnt + (tx_wr ? 3'd1 : 3'd0) - (tx_load ? 3'd1 : 3'd0);

            if (tx_load) begin
                txbusy <= 1'b1;
                txbit  <= 4'd0;
                txsub  <= 6'd0;
                txsh   <= txmem[txrp];
                txd_o  <= 1'b0;
            end else if (txbusy) begin
                if (txsub == 6'd63) begin
                    txsub <= 6'd0;
                    if (txbit == 4'd9) begin
                        txbusy <= 1'b0;
                        txd_o  <= 1'b1;
                    end else begin
                        txbit <= txbit + 4'd1;
                        txd_o <= (txbit == 4'd8) ? 1'b1 : txsh[txbit];
                    end
                end else begin
                    txsub <= txsub + 6'd1;
                end
            end else begin
                txd_o <= 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Receiver
    // ------------------------------------------------------------------
    logic       rxd_s1, rxd_s, rxd_p;
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxbusy;
    logic [3:0] rxbit;
    logic [5:0] rxc;
    logic [7:0] rxsh;

    logic rx_edge, rx_push, rx_store;

    assign rx_edge  = !rxbusy && rxd_p && !rxd_s;
    assign rx_push  = rxbusy && (rxc == 6'd31) && (rxbit == 4'd9);
    assign rx_store = rx_push && (rxcnt != 3'd4);

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s  <= 1'b1;
            rxd_p  <= 1'b1;
            rxbusy <= 1'b0;
            rxbit  <= 4'd0;
            rxc    <= 6'd0;
            rxsh   <= 8'd0;
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s  <= rxd_s1;
            rxd_p  <= rxd_s;

            if (rx_store) begin
                rxmem[rxwp] <= rxsh;
                rxwp <= rxwp + 2'd1;
            end
            if (rx_rd_i)
                rxrp <= rxrp + 2'd1;

            rxcnt <= rxcnt + (rx_store ? 3'd1 : 3'd0) - (rx_rd_i ? 3'd1 : 3'd0);

            if (rx_edge) begin
                rxbusy <= 1'b1;
                rxbit  <= 4'd0;
                rxc    <= 6'd0;
            end else if (rxbusy) begin
                rxc <= rxc + 6'd1;
                if (rxc == 6'd63)
                    rxbit <= rxbit + 4'd1;
                if (rxc == 6'd31) begin
                    if (rxbit == 4'd0) begin
                        if (rxd_s)               // false start
                            rxbusy <= 1'b0;
                    end else if (rxbit == 4'd9) begin
                        rxbusy <= 1'b0;          // stop bit sampled; frame done
                    end else begin
                        rxsh <= {rxd_s, rxsh[7:1]};
                    end
                end
            end
        end
    end

endmodule
