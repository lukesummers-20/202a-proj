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
    logic [5:0] txcyc;
    logic [3:0] txbidx;
    logic [9:0] txsh;
    logic       tx_pop;

    assign tx_pop = !txbusy && !cts_i && (txcnt != 3'd0);

    always_comb begin
        txd_o = txbusy ? txsh[0] : 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txbusy  <= 1'b0;
            txcyc   <= 6'd0;
            txbidx  <= 4'd0;
            txsh    <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp   <= txrp + 2'd1;
                txsh   <= {1'b1, txmem[txrp], 1'b0};
                txbusy <= 1'b1;
                txcyc  <= 6'd0;
                txbidx <= 4'd0;
            end else if (txbusy) begin
                if (txcyc == 6'd63) begin
                    txcyc  <= 6'd0;
                    txsh   <= {1'b1, txsh[9:1]};
                    txbidx <= txbidx + 4'd1;
                    if (txbidx == 4'd9)
                        txbusy <= 1'b0;
                end else begin
                    txcyc <= txcyc + 6'd1;
                end
            end
            txcnt <= txcnt + {2'b0, tx_wr_i} - {2'b0, tx_pop};
        end
    end

    assign tx_full_o = (txcnt == 3'd4);

    // ---------------- Receive side ----------------
    logic       rxd_s1, rxd_s2;
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxbusy;
    logic [5:0] rxcyc;
    logic [3:0] rxbidx;
    logic [7:0] rxsh;
    logic       rx_sample;
    logic       rx_push;
    logic       rx_pop;

    assign rx_sample = rxbusy && (rxcyc == 6'd31);
    assign rx_push   = rx_sample && (rxbidx == 4'd9) && (rxcnt < 3'd4);
    assign rx_pop    = rx_rd_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1  <= 1'b1;
            rxd_s2  <= 1'b1;
            rxbusy  <= 1'b0;
            rxcyc   <= 6'd0;
            rxbidx  <= 4'd0;
            rxsh    <= 8'd0;
            rxwp    <= 2'd0;
            rxrp    <= 2'd0;
            rxcnt   <= 3'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (!rxbusy) begin
                if (rxd_s2 == 1'b0) begin
                    rxbusy <= 1'b1;
                    rxcyc  <= 6'd0;
                    rxbidx <= 4'd0;
                end
            end else begin
                rxcyc <= rxcyc + 6'd1;
                if (rxcyc == 6'd31) begin
                    rxbidx <= rxbidx + 4'd1;
                    if (rxbidx >= 4'd1 && rxbidx <= 4'd8)
                        rxsh <= {rxd_s2, rxsh[7:1]};
                    if (rxbidx == 4'd9)
                        rxbusy <= 1'b0;
                end
            end

            if (rx_push) begin
                rxmem[rxwp] <= rxsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b0, rx_push} - {2'b0, rx_pop};
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
