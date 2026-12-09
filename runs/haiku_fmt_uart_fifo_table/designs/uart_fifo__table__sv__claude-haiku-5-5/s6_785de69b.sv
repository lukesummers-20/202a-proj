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
    // Transmit FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] txmem [4];
    logic [1:0] txwr;
    logic [1:0] txrd;
    logic [2:0] txcnt;

    // Transmitter state
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [9:0] tx_frame;

    logic       start_tx;
    assign start_tx = !tx_busy && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwr    <= 2'd0;
            txrd    <= 2'd0;
            txcnt   <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txmem[txwr] <= tx_data_i;
                txwr        <= txwr + 2'd1;
            end

            if (start_tx) begin
                tx_frame <= {1'b1, txmem[txrd], 1'b0};
                txrd     <= txrd + 2'd1;
                tx_busy  <= 1'b1;
                tx_tick  <= 6'd0;
                tx_bit   <= 4'd0;
            end else if (tx_busy) begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    if (tx_bit == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end
            end

            txcnt <= txcnt + {2'b0, tx_wr_i} - {2'b0, start_tx};
        end
    end

    always_comb begin
        txd_o     = tx_busy ? tx_frame[tx_bit] : 1'b1;
        tx_full_o = (txcnt == 3'd4);
    end

    // ------------------------------------------------------------------
    // Receive synchronizer
    // ------------------------------------------------------------------
    logic rxd_q1, rxd_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_q1 <= 1'b1;
            rxd_s  <= 1'b1;
        end else begin
            rxd_q1 <= rxd_i;
            rxd_s  <= rxd_q1;
        end
    end

    // ------------------------------------------------------------------
    // Receiver
    // ------------------------------------------------------------------
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_shift;
    logic       rx_push;

    assign rx_push = rx_busy && (rx_cnt == 6'd32) && (rx_bit == 4'd9);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy  <= 1'b0;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_shift <= 8'd0;
        end else begin
            if (!rx_busy) begin
                if (!rxd_s) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
                if (rx_cnt == 6'd32) begin
                    if (rx_bit == 4'd0) begin
                        // start bit check: abort if not low
                        if (rxd_s)
                            rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_shift <= {rxd_s, rx_shift[7:1]};
                    end else begin
                        // stop bit sample: frame complete
                        rx_busy <= 1'b0;
                    end
                end else if (rx_cnt == 6'd63) begin
                    rx_bit <= rx_bit + 4'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwr;
    logic [1:0] rxrd;
    logic [2:0] rxcnt;

    logic rx_store;
    assign rx_store = rx_push && (rxcnt < 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwr  <= 2'd0;
            rxrd  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_store) begin
                rxmem[rxwr] <= rx_shift;
                rxwr        <= rxwr + 2'd1;
            end
            if (rx_rd_i && rxcnt != 3'd0) begin
                rxrd <= rxrd + 2'd1;
            end
            rxcnt <= rxcnt + {2'b0, rx_store} - {2'b0, (rx_rd_i && rxcnt != 3'd0)};
        end
    end

    always_comb begin
        rx_data_o   = rxmem[rxrd];
        rx_empty_o  = (rxcnt == 3'd0);
        rts_o       = (rxcnt == 3'd4);
    end

endmodule
