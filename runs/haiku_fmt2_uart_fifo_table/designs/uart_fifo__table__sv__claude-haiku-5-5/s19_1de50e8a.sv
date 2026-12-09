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
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       txbusy;
    logic [5:0] txcyc;
    logic [3:0] txnb;
    logic [9:0] txsh;

    logic       txstart;
    logic       txpush;

    always_comb begin
        txstart = !txbusy && !cts_i && (txcnt != 3'd0);
        txpush  = tx_wr_i;
    end

    always_comb begin
        txd_o = txbusy ? txsh[0] : 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp   <= 2'd0;
            txrp   <= 2'd0;
            txcnt  <= 3'd0;
            txbusy <= 1'b0;
            txcyc  <= 6'd0;
            txnb   <= 4'd0;
            txsh   <= 10'h3FF;
        end else begin
            if (txpush) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (txstart) begin
                txrp <= txrp + 2'd1;
            end
            txcnt <= txcnt + {2'b00, txpush} - {2'b00, txstart};

            if (txstart) begin
                txbusy <= 1'b1;
                txcyc  <= 6'd0;
                txnb   <= 4'd0;
                txsh   <= {1'b1, txmem[txrp], 1'b0};
            end else if (txbusy) begin
                if (txcyc == 6'd63) begin
                    txcyc <= 6'd0;
                    if (txnb == 4'd9) begin
                        txbusy <= 1'b0;
                    end else begin
                        txnb <= txnb + 4'd1;
                        txsh <= {1'b1, txsh[9:1]};
                    end
                end else begin
                    txcyc <= txcyc + 6'd1;
                end
            end
        end
    end

    assign tx_full_o = (txcnt == 3'd4);

    // ---------------- Receive side ----------------
    logic       rx_m, rx_s;
    logic       rbusy;
    logic [5:0] rcyc;
    logic [3:0] rbi;
    logic [7:0] rsh;

    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxpush;

    always_comb begin
        rxpush = rbusy && (rcyc == 6'd31) && (rbi == 4'd9) && (rxcnt < 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_m   <= 1'b1;
            rx_s   <= 1'b1;
            rbusy  <= 1'b0;
            rcyc   <= 6'd0;
            rbi    <= 4'd0;
            rsh    <= 8'd0;
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
        end else begin
            rx_m <= rxd_i;
            rx_s <= rx_m;

            if (!rbusy) begin
                if (!rx_s) begin
                    rbusy <= 1'b1;
                    rcyc  <= 6'd0;
                    rbi   <= 4'd0;
                end
            end else begin
                if (rcyc == 6'd63) begin
                    rcyc <= 6'd0;
                    rbi  <= rbi + 4'd1;
                end else begin
                    rcyc <= rcyc + 6'd1;
                end

                if (rcyc == 6'd31) begin
                    if (rbi >= 4'd1 && rbi <= 4'd8) begin
                        rsh <= {rx_s, rsh[7:1]};
                    end
                    if (rbi == 4'd9) begin
                        rbusy <= 1'b0;
                    end
                end
            end

            if (rxpush) begin
                rxmem[rxwp] <= rsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_rd_i) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rxpush} - {2'b00, rx_rd_i};
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
