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

    typedef enum logic [0:0] {IDLE = 1'b0, BUSY = 1'b1} st_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    st_t        txst;
    logic [7:0] txsr;
    logic [3:0] txbn;
    logic [5:0] txsc;
    logic       tx_wr_ok;
    logic       start_tx;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_wr_ok  = tx_wr_i && (txcnt != 3'd4);
    assign start_tx  = (txst == IDLE) && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= '0;
            txrp  <= '0;
            txcnt <= '0;
            txst  <= IDLE;
            txd_o <= 1'b1;
            txsr  <= '0;
            txbn  <= '0;
            txsc  <= '0;
        end else begin
            if (tx_wr_ok) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (start_tx)
                txrp <= txrp + 2'd1;
            txcnt <= txcnt + {2'b0, tx_wr_ok} - {2'b0, start_tx};

            if (txst == IDLE) begin
                if (start_tx) begin
                    txst  <= BUSY;
                    txd_o <= 1'b0;
                    txsr  <= txmem[txrp];
                    txbn  <= 4'd0;
                    txsc  <= 6'd0;
                end
            end else begin
                txsc <= txsc + 6'd1;
                if (txsc == 6'd63) begin
                    if (txbn < 4'd8) begin
                        txd_o <= txsr[0];
                        txsr  <= {1'b0, txsr[7:1]};
                        txbn  <= txbn + 4'd1;
                    end else if (txbn == 4'd8) begin
                        txd_o <= 1'b1;          // stop bit
                        txbn  <= 4'd9;
                    end else begin
                        txst  <= IDLE;          // stop bit complete
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs2;
    st_t        rxst;
    logic [3:0] rxbn;
    logic [5:0] rxsc;
    logic [7:0] rxsr;
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       byte_done;
    logic       rx_push_ok;
    logic       rx_pop_ok;

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];
    assign rx_pop_ok  = rx_rd_i && (rxcnt != 3'd0);
    assign byte_done  = (rxst == BUSY) && (rxsc == 6'd31) && (rxbn == 4'd9);
    assign rx_push_ok = byte_done && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        rxs1 <= rxd_i;
        rxs2 <= rxs1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxst  <= IDLE;
            rxbn  <= '0;
            rxsc  <= '0;
            rxsr  <= '0;
            rxwp  <= '0;
            rxrp  <= '0;
            rxcnt <= '0;
        end else begin
            if (rx_push_ok) begin
                rxmem[rxwp] <= rxsr;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop_ok)
                rxrp <= rxrp + 2'd1;
            rxcnt <= rxcnt + {2'b0, rx_push_ok} - {2'b0, rx_pop_ok};

            if (rxst == IDLE) begin
                if (!rxs2) begin
                    rxst <= BUSY;
                    rxsc <= 6'd0;
                    rxbn <= 4'd0;
                end
            end else begin
                rxsc <= rxsc + 6'd1;
                if (rxsc == 6'd31) begin
                    if (rxbn >= 4'd1 && rxbn <= 4'd8)
                        rxsr <= {rxs2, rxsr[7:1]};
                    rxbn <= rxbn + 4'd1;
                    if (rxbn == 4'd9)
                        rxst <= IDLE;
                end
            end
        end
    end

endmodule
