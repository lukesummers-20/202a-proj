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
    // Transmit side
    // ------------------------------------------------------------------
    logic [7:0] txm [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       txbusy;
    logic [5:0] txcyc;
    logic [3:0] txidx;
    logic [7:0] txsh;
    logic       txpush, txpop;

    assign txpush    = tx_wr_i && (txcnt != 3'd4);
    assign txpop     = !txbusy && !cts_i && (txcnt != 3'd0);
    assign tx_full_o = (txcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (txpush) begin
            txm[txwp] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp   <= 2'd0;
            txrp   <= 2'd0;
            txcnt  <= 3'd0;
            txbusy <= 1'b0;
            txcyc  <= 6'd0;
            txidx  <= 4'd0;
            txsh   <= 8'd0;
            txd_o  <= 1'b1;
        end else begin
            // FIFO pointers and count
            if (txpush) txwp <= txwp + 2'd1;
            if (txpop)  txrp <= txrp + 2'd1;
            if (txpush && !txpop)      txcnt <= txcnt + 3'd1;
            else if (txpop && !txpush) txcnt <= txcnt - 3'd1;

            // Transmitter
            if (!txbusy) begin
                txd_o <= 1'b1;
                if (txpop) begin
                    txbusy <= 1'b1;
                    txd_o  <= 1'b0;          // start bit begins
                    txcyc  <= 6'd0;
                    txidx  <= 4'd0;
                    txsh   <= txm[txrp];
                end
            end else begin
                if (txcyc == 6'd63) begin
                    txcyc <= 6'd0;
                    txidx <= txidx + 4'd1;
                    if (txidx == 4'd9) begin
                        txbusy <= 1'b0;      // stop bit complete
                        txd_o  <= 1'b1;
                    end else if (txidx == 4'd8) begin
                        txd_o  <= 1'b1;      // stop bit begins
                    end else begin
                        txd_o  <= txsh[0];   // data bits 0..7
                        txsh   <= {1'b0, txsh[7:1]};
                    end
                end else begin
                    txcyc <= txcyc + 6'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxd_s1, rxd_s;
    logic       rxbusy;
    logic [5:0] rxcyc;
    logic [3:0] rxidx;
    logic [7:0] rxsh;
    logic [7:0] rxm [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxpush;

    assign rxpush     = rxbusy && (rxidx == 4'd9) && (rxcyc == 6'd31) && (rxcnt != 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxm[rxrp];

    // Synchronise the asynchronous serial input
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s  <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s  <= rxd_s1;
        end
    end

    always_ff @(posedge clk) begin
        if (rxpush) begin
            rxm[rxwp] <= rxsh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxbusy <= 1'b0;
            rxcyc  <= 6'd0;
            rxidx  <= 4'd0;
            rxsh   <= 8'd0;
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
        end else begin
            // FIFO pointers and count
            if (rxpush)  rxwp <= rxwp + 2'd1;
            if (rx_rd_i) rxrp <= rxrp + 2'd1;
            if (rxpush && !rx_rd_i)      rxcnt <= rxcnt + 3'd1;
            else if (rx_rd_i && !rxpush) rxcnt <= rxcnt - 3'd1;

            // Frame reception
            if (!rxbusy) begin
                rxcyc <= 6'd0;
                rxidx <= 4'd0;
                if (!rxd_s) rxbusy <= 1'b1;   // start bit detected
            end else begin
                if (rxcyc == 6'd63) begin
                    rxcyc <= 6'd0;
                    rxidx <= rxidx + 4'd1;
                end else begin
                    rxcyc <= rxcyc + 6'd1;
                end

                // Sample at the centre of each bit
                if (rxcyc == 6'd31) begin
                    if (rxidx >= 4'd1 && rxidx <= 4'd8)
                        rxsh <= {rxd_s, rxsh[7:1]};
                    if (rxidx == 4'd9)
                        rxbusy <= 1'b0;      // frame done at stop-bit centre
                end
            end
        end
    end

endmodule
