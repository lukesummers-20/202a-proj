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

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       txbusy;
    logic [5:0] txc;
    logic [3:0] txbit;
    logic [7:0] txbyte;

    logic       tx_push, tx_start;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_push   = tx_wr_i && (txcnt != 3'd4);
    assign tx_start  = !txbusy && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txbusy  <= 1'b0;
            txc     <= 6'd0;
            txbit   <= 4'd0;
            txbyte  <= 8'd0;
            txd_o   <= 1'b1;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end

            if (tx_start) begin
                txrp   <= txrp + 2'd1;
                txbyte <= txmem[txrp];
                txbusy <= 1'b1;
                txd_o  <= 1'b0;      // start bit
                txbit  <= 4'd0;
                txc    <= 6'd0;
            end else if (txbusy) begin
                if (txc == 6'd63) begin
                    txc <= 6'd0;
                    if (txbit == 4'd9) begin
                        txbusy <= 1'b0;
                        txd_o  <= 1'b1;   // stop bit done, line idle
                        txbit  <= 4'd0;
                    end else begin
                        txbit <= txbit + 4'd1;
                        txd_o <= (txbit == 4'd8) ? 1'b1 : txbyte[txbit[2:0]];
                    end
                end else begin
                    txc <= txc + 6'd1;
                end
            end

            if (tx_push && !tx_start)
                txcnt <= txcnt + 3'd1;
            else if (!tx_push && tx_start)
                txcnt <= txcnt - 3'd1;
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs;          // synchronizer
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxbusy;
    logic [5:0] rxc;
    logic [3:0] rxbit;
    logic [7:0] rxsh;

    logic       rx_push, rx_pop;

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_pop     = rx_rd_i && (rxcnt != 3'd0);
    assign rx_push    = rxbusy && (rxc == 6'd31) && (rxbit == 4'd9) && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        rxs1 <= rxd_i;
        rxs  <= rxs1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
            rxbusy <= 1'b0;
            rxc    <= 6'd0;
            rxbit  <= 4'd0;
            rxsh   <= 8'd0;
        end else begin
            if (rx_push) begin
                rxmem[rxwp] <= rxsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end

            if (rx_push && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_push && rx_pop)
                rxcnt <= rxcnt - 3'd1;

            if (!rxbusy) begin
                if (!rxs) begin
                    rxbusy <= 1'b1;
                    rxc    <= 6'd0;
                    rxbit  <= 4'd0;
                end
            end else begin
                if (rxc == 6'd63) begin
                    rxc   <= 6'd0;
                    rxbit <= rxbit + 4'd1;
                end else begin
                    rxc <= rxc + 6'd1;
                end

                if (rxc == 6'd31) begin
                    if (rxbit >= 4'd1 && rxbit <= 4'd8) begin
                        rxsh <= {rxs, rxsh[7:1]};
                    end else if (rxbit == 4'd9) begin
                        rxbusy <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
