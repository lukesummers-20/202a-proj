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
    logic [7:0] txm [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       txbusy;
    logic [5:0] txc;
    logic [3:0] txbi;
    logic [9:0] txframe;
    logic       tx_wr_ok;
    logic       tx_pop;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_wr_ok  = tx_wr_i && (txcnt != 3'd4);
    assign tx_pop    = !txbusy && (txcnt != 3'd0) && !cts_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txbusy  <= 1'b0;
            txc     <= 6'd0;
            txbi    <= 4'd0;
            txframe <= 10'h3FF;
            txd_o   <= 1'b1;
        end else begin
            if (!txbusy) begin
                if (tx_pop) begin
                    txbusy  <= 1'b1;
                    txc     <= 6'd0;
                    txbi    <= 4'd0;
                    txframe <= {1'b1, txm[txrp], 1'b0};
                    txd_o   <= 1'b0;
                    txrp    <= txrp + 2'd1;
                end
            end else begin
                if (txc == 6'd63) begin
                    txc <= 6'd0;
                    if (txbi == 4'd9) begin
                        txbusy <= 1'b0;
                        txd_o  <= 1'b1;
                    end else begin
                        txbi  <= txbi + 4'd1;
                        txd_o <= txframe[txbi + 4'd1];
                    end
                end else begin
                    txc <= txc + 6'd1;
                end
            end

            if (tx_wr_ok) begin
                txm[txwp] <= tx_data_i;
                txwp      <= txwp + 2'd1;
            end
            txcnt <= txcnt + {2'b0, tx_wr_ok} - {2'b0, tx_pop};
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxact;
    logic [5:0] rxp;
    logic [3:0] rxidx;
    logic [7:0] rxsh;
    logic       rx_push;
    logic       rx_pushok;
    logic       rx_pop;

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxm[rxrp];
    assign rx_pushok  = rx_push && (rxcnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rxcnt != 3'd0);

    always_comb begin
        rx_push = 1'b0;
        if (rxact && rxp == 6'd31 && rxidx == 4'd9)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
            rxact  <= 1'b0;
            rxp    <= 6'd0;
            rxidx  <= 4'd0;
            rxsh   <= 8'd0;
        end else begin
            if (!rxact) begin
                if (!rxd_i) begin
                    rxact <= 1'b1;
                    rxp   <= 6'd0;
                    rxidx <= 4'd0;
                end
            end else begin
                if (rxp == 6'd63) begin
                    rxp   <= 6'd0;
                    rxidx <= rxidx + 4'd1;
                end else begin
                    rxp <= rxp + 6'd1;
                end

                if (rxp == 6'd31) begin
                    if (rxidx >= 4'd1 && rxidx <= 4'd8)
                        rxsh <= {rxd_i, rxsh[7:1]};
                    else if (rxidx == 4'd9)
                        rxact <= 1'b0;
                end
            end

            if (rx_pushok) begin
                rxm[rxwp] <= rxsh;
                rxwp      <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b0, rx_pushok} - {2'b0, rx_pop};
        end
    end

endmodule
