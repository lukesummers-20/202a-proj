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

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    // ---------------- Transmitter ----------------
    logic       tx_busy;
    logic [9:0] tx_sh;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic       tx_start;

    assign tx_start = !tx_busy && !cts_i && (txcnt != 3'd0);
    assign tx_full_o = (txcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= 2'd0;
            txrp  <= 2'd0;
            txcnt <= 3'd0;
        end else begin
            if (tx_wr_i && (txcnt != 3'd4)) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (tx_start) begin
                txrp <= txrp + 2'd1;
            end
            if ((tx_wr_i && (txcnt != 3'd4)) && !tx_start)
                txcnt <= txcnt + 3'd1;
            else if (!(tx_wr_i && (txcnt != 3'd4)) && tx_start)
                txcnt <= txcnt - 3'd1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy <= 1'b0;
            tx_sh   <= 10'h3FF;
            tx_cnt  <= 6'd0;
            tx_bit  <= 4'd0;
            txd_o   <= 1'b1;
        end else if (!tx_busy) begin
            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_sh   <= {1'b1, txmem[txrp], 1'b0};
                txd_o   <= 1'b0;
                tx_cnt  <= 6'd0;
                tx_bit  <= 4'd0;
            end
        end else begin
            if (tx_cnt == 6'd63) begin
                tx_cnt <= 6'd0;
                tx_sh  <= tx_sh >> 1;
                tx_bit <= tx_bit + 4'd1;
                if (tx_bit == 4'd9) begin
                    tx_busy <= 1'b0;
                    txd_o   <= 1'b1;
                end else begin
                    txd_o <= tx_sh[1];
                end
            end else begin
                tx_cnt <= tx_cnt + 6'd1;
            end
        end
    end

    // ---------------- Receiver ----------------
    logic       rxs1, rxs2;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    assign rx_push = rx_busy && (rx_cnt == 6'd31) && (rx_bit == 4'd9);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1    <= 1'b1;
            rxs2    <= 1'b1;
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;
            if (!rx_busy) begin
                if (!rxs2) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd1;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd63)
                    rx_cnt <= 6'd0;
                else
                    rx_cnt <= rx_cnt + 6'd1;

                if (rx_cnt == 6'd31) begin
                    rx_bit <= rx_bit + 4'd1;
                    if (rx_bit == 4'd0) begin
                        // start bit sample: abort if not a real start
                        if (rxs2)
                            rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxs2, rx_sh[7:1]};
                    end else begin
                        // stop bit sample: frame complete
                        rx_busy <= 1'b0;
                    end
                end
            end
        end
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rx_do_push, rx_do_pop;

    assign rx_do_push = rx_push && (rxcnt != 3'd4);
    assign rx_do_pop  = rx_rd_i && (rxcnt != 3'd0);

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_do_push) begin
                rxmem[rxwp] <= rx_sh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_do_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            if (rx_do_push && !rx_do_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_do_push && rx_do_pop)
                rxcnt <= rxcnt - 3'd1;
        end
    end

endmodule
