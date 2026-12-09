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
    logic [1:0] txwr, txrd;
    logic [2:0] txcnt;
    logic       txbusy;
    logic [3:0] txbit;
    logic [5:0] txcyc;
    logic [7:0] txsh;
    logic       txd;
    logic       tx_pop;

    assign txd_o     = txd;
    assign tx_full_o = (txcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwr    <= '0;
            txrd    <= '0;
            txcnt   <= '0;
            txbusy  <= 1'b0;
            txbit   <= '0;
            txcyc   <= '0;
            txsh    <= '0;
            txd     <= 1'b1;
            tx_pop  <= 1'b0;
        end else begin
            tx_pop <= 1'b0;
            if (tx_wr_i) begin
                txm[txwr] <= tx_data_i;
                txwr      <= txwr + 2'd1;
            end
            if (!txbusy) begin
                txd <= 1'b1;
                if (!cts_i && txcnt != 3'd0) begin
                    txbusy <= 1'b1;
                    txd    <= 1'b0;          // start bit
                    txbit  <= '0;
                    txcyc  <= '0;
                    txsh   <= txm[txrd];
                    txrd   <= txrd + 2'd1;
                    tx_pop <= 1'b1;
                end
            end else begin
                if (txcyc == 6'd63) begin
                    txcyc <= '0;
                    if (txbit == 4'd9) begin
                        txbusy <= 1'b0;     // stop bit finished, txd stays 1
                        txd    <= 1'b1;
                    end else begin
                        txbit <= txbit + 4'd1;
                        if (txbit < 4'd8) begin
                            txd <= txsh[0];
                            txsh <= {1'b0, txsh[7:1]};
                        end else begin
                            txd <= 1'b1;    // stop bit
                        end
                    end
                end else begin
                    txcyc <= txcyc + 6'd1;
                end
            end
            // count update: write and pop may happen in the same cycle
            case ({tx_wr_i, tx_pop})
                2'b10:   txcnt <= txcnt + 3'd1;
                2'b01:   txcnt <= txcnt - 3'd1;
                default: txcnt <= txcnt;
            endcase
        end
    end

    // ---------------- Receive synchroniser ----------------
    logic rxs1, rxs;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs  <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;
        end
    end

    // ---------------- Receive frame logic ----------------
    logic       rxbusy;
    logic [3:0] rxbit;
    logic [5:0] rxcyc;
    logic [7:0] rxsh;
    logic       rxpush;
    logic       rxpop;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxbusy <= 1'b0;
            rxbit  <= '0;
            rxcyc  <= '0;
            rxsh   <= '0;
            rxpush <= 1'b0;
        end else begin
            rxpush <= 1'b0;
            if (!rxbusy) begin
                if (!rxs) begin
                    rxbusy <= 1'b1;
                    rxbit  <= '0;
                    rxcyc  <= 6'd1;
                end
            end else begin
                if (rxcyc == 6'd63) begin
                    rxcyc <= '0;
                    rxbit <= rxbit + 4'd1;
                end else begin
                    rxcyc <= rxcyc + 6'd1;
                end
                if (rxcyc == 6'd31) begin
                    if (rxbit == 4'd9) begin
                        // mid stop bit: finish frame, store byte if stop bit is 1
                        rxbusy <= 1'b0;
                        if (rxs) rxpush <= 1'b1;
                    end else if (rxbit != 4'd0) begin
                        rxsh <= {rxs, rxsh[7:1]};
                    end
                end
            end
        end
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rxwr, rxrd;
    logic [2:0] rxcnt;

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

    always_comb begin
        rx_data_o = rxm[rxrd];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwr  <= '0;
            rxrd  <= '0;
            rxcnt <= '0;
        end else begin
            if (rxpush && rxcnt != 3'd4) begin
                rxm[rxwr] <= rxsh;
                rxwr      <= rxwr + 2'd1;
            end
            if (rx_rd_i && rxcnt != 3'd0) begin
                rxrd <= rxrd + 2'd1;
            end
            case ({(rxpush && rxcnt != 3'd4), (rx_rd_i && rxcnt != 3'd0)})
                2'b10:   rxcnt <= rxcnt + 3'd1;
                2'b01:   rxcnt <= rxcnt - 3'd1;
                default: rxcnt <= rxcnt;
            endcase
        end
    end

endmodule
