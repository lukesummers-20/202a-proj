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
    // Input synchronizer for rxd_i (asynchronous input)
    // ------------------------------------------------------------------
    logic [1:0] rxs_ff;
    logic       rxd_s;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs_ff <= 2'b11;
        end else begin
            rxs_ff <= {rxs_ff[0], rxd_i};
        end
    end

    assign rxd_s = rxs_ff[1];

    // ------------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    logic       txbusy;
    logic [5:0] txcyc;
    logic [3:0] txbit;
    logic [9:0] txframe;

    logic       tx_start;
    logic       tx_push;

    assign tx_push  = tx_wr_i;
    assign tx_start = !txbusy && !cts_i && (txcnt != 3'd0);

    // Memory (no reset needed)
    always_ff @(posedge clk) begin
        if (tx_push) begin
            txmem[txwp] <= tx_data_i;
        end
    end

    // Control
    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txbusy  <= 1'b0;
            txcyc   <= 6'd0;
            txbit   <= 4'd0;
            txframe <= 10'h3FF;
        end else begin
            if (tx_push) begin
                txwp <= txwp + 2'd1;
            end

            if (tx_start) begin
                txrp    <= txrp + 2'd1;
                txframe <= {1'b1, txmem[txrp], 1'b0};
                txbusy  <= 1'b1;
                txcyc   <= 6'd0;
                txbit   <= 4'd0;
            end else if (txbusy) begin
                if (txcyc == 6'd63) begin
                    txcyc <= 6'd0;
                    if (txbit == 4'd9) begin
                        txbusy <= 1'b0;
                    end else begin
                        txbit <= txbit + 4'd1;
                    end
                end else begin
                    txcyc <= txcyc + 6'd1;
                end
            end

            txcnt <= txcnt + {2'b00, tx_push} - {2'b00, tx_start};
        end
    end

    assign txd_o     = txbusy ? txframe[txbit] : 1'b1;
    assign tx_full_o = (txcnt == 3'd4);

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;

    logic       rxbusy;
    logic [5:0] rxcyc;
    logic [3:0] rxbit;
    logic [7:0] rxsh;

    logic       rx_push;
    logic       rx_pop;

    assign rx_push = rxbusy && (rxcyc == 6'd31) && (rxbit == 4'd9) && rxd_s && (rxcnt < 3'd4);
    assign rx_pop  = rx_rd_i && (rxcnt != 3'd0);

    // Memory (no reset needed)
    always_ff @(posedge clk) begin
        if (rx_push) begin
            rxmem[rxwp] <= rxsh;
        end
    end

    // Control
    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
            rxbusy <= 1'b0;
            rxcyc  <= 6'd0;
            rxbit  <= 4'd0;
            rxsh   <= 8'd0;
        end else begin
            if (rx_push) begin
                rxwp <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (!rxbusy) begin
                if (!rxd_s) begin
                    rxbusy <= 1'b1;
                    rxcyc  <= 6'd0;
                    rxbit  <= 4'd0;
                end
            end else begin
                rxcyc <= rxcyc + 6'd1;

                if (rxcyc == 6'd31) begin
                    if (rxbit == 4'd9) begin
                        // stop bit sample: frame complete
                        rxbusy <= 1'b0;
                    end else if (rxbit != 4'd0) begin
                        rxsh[rxbit - 4'd1] <= rxd_s;
                    end
                end

                if (rxcyc == 6'd63) begin
                    rxbit <= rxbit + 4'd1;
                end
            end
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
