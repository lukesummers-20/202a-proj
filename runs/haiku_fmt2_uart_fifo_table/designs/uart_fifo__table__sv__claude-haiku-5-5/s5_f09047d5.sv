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
    logic [5:0] txtick;
    logic [3:0] txbit;
    logic [9:0] txframe;

    logic tx_push, tx_pop;

    assign tx_push    = tx_wr_i;
    assign tx_pop     = !txbusy && (txcnt != 3'd0) && !cts_i;
    assign tx_full_o  = (txcnt == 3'd4);
    assign txd_o      = txbusy ? txframe[txbit] : 1'b1;

    // Transmit FIFO storage (no reset needed)
    always_ff @(posedge clk) begin
        if (tx_push) begin
            txm[txwp] <= tx_data_i;
        end
    end

    // Transmit control
    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            txbusy  <= 1'b0;
            txtick  <= 6'd0;
            txbit   <= 4'd0;
            txframe <= 10'h3FF;
        end else begin
            if (tx_push) begin
                txwp <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp    <= txrp + 2'd1;
                txframe <= {1'b1, txm[txrp], 1'b0};
                txbusy  <= 1'b1;
                txtick  <= 6'd0;
                txbit   <= 4'd0;
            end else if (txbusy) begin
                txtick <= txtick + 6'd1;
                if (txtick == 6'd63) begin
                    if (txbit == 4'd9) begin
                        txbusy <= 1'b0;
                    end else begin
                        txbit <= txbit + 4'd1;
                    end
                end
            end
            txcnt <= txcnt + {2'b00, tx_push} - {2'b00, tx_pop};
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxs1, rxs2;
    logic [7:0] rxm [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxbusy;
    logic [5:0] rxtick;
    logic [3:0] rxbit;
    logic [7:0] rxsh;

    logic rx_store;

    assign rx_store    = rxbusy && (rxtick == 6'd31) && (rxbit == 4'd9) && (rxcnt != 3'd4);
    assign rx_data_o   = rxm[rxrp];
    assign rx_empty_o  = (rxcnt == 3'd0);
    assign rts_o       = (rxcnt == 3'd4);

    // Receive FIFO storage (no reset needed)
    always_ff @(posedge clk) begin
        if (rx_store) begin
            rxm[rxwp] <= rxsh;
        end
    end

    // Receive control
    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1   <= 1'b1;
            rxs2   <= 1'b1;
            rxwp   <= 2'd0;
            rxrp   <= 2'd0;
            rxcnt  <= 3'd0;
            rxbusy <= 1'b0;
            rxtick <= 6'd0;
            rxbit  <= 4'd0;
            rxsh   <= 8'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;

            if (rx_store) begin
                rxwp <= rxwp + 2'd1;
            end
            if (rx_rd_i) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_store} - {2'b00, rx_rd_i};

            if (!rxbusy) begin
                if (!rxs2) begin
                    rxbusy <= 1'b1;
                    rxtick <= 6'd0;
                    rxbit  <= 4'd0;
                end
            end else begin
                rxtick <= rxtick + 6'd1;
                if (rxtick == 6'd31) begin
                    rxbit <= rxbit + 4'd1;
                    if (rxbit >= 4'd1 && rxbit <= 4'd8) begin
                        rxsh[rxbit - 4'd1] <= rxs2;
                    end
                    if (rxbit == 4'd9) begin
                        rxbusy <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
