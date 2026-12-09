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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wptr;
    logic [1:0] tx_rptr;
    logic [2:0] tx_count;
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bitn;
    logic [7:0] tx_sh;
    logic       tx_push;
    logic       tx_start;

    assign tx_full_o = (tx_count == 3'd4);
    assign tx_push   = tx_wr_i && (tx_count != 3'd4);
    assign tx_start  = !tx_busy && (tx_count != 3'd0) && !cts_i;

    always_ff @(posedge clk) begin
        if (tx_push) begin
            tx_mem[tx_wptr] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr  <= 2'd0;
            tx_rptr  <= 2'd0;
            tx_count <= 3'd0;
            tx_busy  <= 1'b0;
            tx_cnt   <= 6'd0;
            tx_bitn  <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) tx_wptr <= tx_wptr + 2'd1;
            tx_count <= tx_count + {2'b00, tx_push} - {2'b00, tx_start};

            if (!tx_busy) begin
                if (tx_start) begin
                    tx_busy <= 1'b1;
                    tx_bitn <= 4'd0;
                    tx_cnt  <= 6'd0;
                    txd_o   <= 1'b0;
                    tx_sh   <= tx_mem[tx_rptr];
                    tx_rptr <= tx_rptr + 2'd1;
                end else begin
                    txd_o <= 1'b1;
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt  <= 6'd0;
                    tx_bitn <= tx_bitn + 4'd1;
                    if (tx_bitn == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        txd_o <= (tx_bitn < 4'd8) ? tx_sh[tx_bitn[2:0]] : 1'b1;
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic       rxd_s;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wptr;
    logic [1:0] rx_rptr;
    logic [2:0] rx_count;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bitn;
    logic [7:0] rx_sh;
    logic       rx_push;
    logic       rx_pop;
    logic       rx_sample;

    assign rx_sample = rx_busy && (rx_cnt == 6'd31);
    assign rx_push   = rx_sample && (rx_bitn == 4'd9) && rxd_s && (rx_count != 3'd4);
    assign rx_pop    = rx_rd_i && (rx_count != 3'd0);

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rptr];

    always_ff @(posedge clk) begin
        if (rx_push) begin
            rx_mem[rx_wptr] <= rx_sh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s    <= 1'b1;
            rx_wptr  <= 2'd0;
            rx_rptr  <= 2'd0;
            rx_count <= 3'd0;
            rx_busy  <= 1'b0;
            rx_cnt   <= 6'd0;
            rx_bitn  <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            rxd_s <= rxd_i;

            if (rx_push) rx_wptr <= rx_wptr + 2'd1;
            if (rx_pop)  rx_rptr <= rx_rptr + 2'd1;
            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, rx_pop};

            if (!rx_busy) begin
                if (!rxd_s) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_bitn <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd63) begin
                    rx_cnt  <= 6'd0;
                    rx_bitn <= rx_bitn + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end

                if (rx_sample) begin
                    if (rx_bitn == 4'd0) begin
                        if (rxd_s) rx_busy <= 1'b0;   // not a valid start bit
                    end else if (rx_bitn <= 4'd8) begin
                        rx_sh[rx_bitn[2:0] - 3'd1] <= rxd_s;
                    end else begin
                        // stop bit sampled: frame complete
                        rx_busy <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
