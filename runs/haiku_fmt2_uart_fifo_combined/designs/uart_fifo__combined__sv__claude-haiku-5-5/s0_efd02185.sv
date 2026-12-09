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
    logic [1:0] txwr, txrd;
    logic [2:0] txcnt;
    logic       tx_pop;
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [9:0] tx_sr;

    assign tx_full_o = (txcnt == 3'd4);
    assign txd_o     = tx_busy ? tx_sr[0] : 1'b1;
    assign tx_pop    = !tx_busy && !cts_i && (txcnt != 3'd0);

    // transmit FIFO storage (no reset needed)
    always_ff @(posedge clk) begin
        if (tx_wr_i)
            txmem[txwr] <= tx_data_i;
    end

    // transmit FIFO pointers and count
    always_ff @(posedge clk) begin
        if (rst) begin
            txwr  <= 2'd0;
            txrd  <= 2'd0;
            txcnt <= 3'd0;
        end else begin
            if (tx_wr_i)
                txwr <= txwr + 2'd1;
            if (tx_pop)
                txrd <= txrd + 2'd1;
            if (tx_wr_i && !tx_pop)
                txcnt <= txcnt + 3'd1;
            else if (!tx_wr_i && tx_pop)
                txcnt <= txcnt - 3'd1;
        end
    end

    // transmitter frame engine
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy <= 1'b0;
            tx_cnt  <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sr   <= 10'h3FF;
        end else if (!tx_busy) begin
            if (tx_pop) begin
                tx_busy <= 1'b1;
                tx_cnt  <= 6'd0;
                tx_bit  <= 4'd0;
                tx_sr   <= {1'b1, txmem[txrd], 1'b0};
            end
        end else if (tx_cnt == 6'd63) begin
            tx_cnt <= 6'd0;
            if (tx_bit == 4'd9) begin
                tx_busy <= 1'b0;
            end else begin
                tx_bit <= tx_bit + 4'd1;
                tx_sr  <= {1'b1, tx_sr[9:1]};
            end
        end else begin
            tx_cnt <= tx_cnt + 6'd1;
        end
    end

    // ---------------- Receive side ----------------
    logic       s1, s;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rsr;
    logic       rx_stop_done;
    logic       rx_push;

    logic [7:0] rxmem [0:3];
    logic [1:0] rxwr, rxrd;
    logic [2:0] rxcnt;

    assign rx_stop_done = rx_busy && (rx_cnt == 6'd31) && (rx_bit == 4'd9);
    assign rx_push      = rx_stop_done && (rxcnt != 3'd4);

    // synchronizer for asynchronous serial input
    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s  <= 1'b1;
        end else begin
            s1 <= rxd_i;
            s  <= s1;
        end
    end

    // receiver frame engine
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_bit  <= 4'd0;
            rsr     <= 8'd0;
        end else if (!rx_busy) begin
            if (!s) begin
                rx_busy <= 1'b1;
                rx_cnt  <= 6'd0;
                rx_bit  <= 4'd0;
            end
        end else begin
            if (rx_cnt == 6'd31) begin
                if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                    rsr <= {s, rsr[7:1]};
                if (rx_bit == 4'd9)
                    rx_busy <= 1'b0;
            end
            if (rx_cnt == 6'd63) begin
                rx_cnt <= 6'd0;
                rx_bit <= rx_bit + 4'd1;
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
            end
        end
    end

    // receive FIFO storage (no reset needed)
    always_ff @(posedge clk) begin
        if (rx_push)
            rxmem[rxwr] <= rsr;
    end

    // receive FIFO pointers and count
    always_ff @(posedge clk) begin
        if (rst) begin
            rxwr  <= 2'd0;
            rxrd  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_push)
                rxwr <= rxwr + 2'd1;
            if (rx_rd_i)
                rxrd <= rxrd + 2'd1;
            if (rx_push && !rx_rd_i)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_push && rx_rd_i)
                rxcnt <= rxcnt - 3'd1;
        end
    end

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rx_data_o  = rxmem[rxrd];
    assign rts_o      = (rxcnt == 3'd4);

endmodule
