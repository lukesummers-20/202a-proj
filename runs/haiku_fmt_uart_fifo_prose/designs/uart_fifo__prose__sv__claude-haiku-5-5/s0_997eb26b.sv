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
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_c;
    logic [3:0] tx_idx;
    logic [9:0] tx_sh;
    logic       tx_push;
    logic       tx_pop;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop    = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_c    <= 6'd0;
            tx_idx  <= 4'd0;
            tx_sh   <= 10'h3FF;
            txd_o   <= 1'b1;
        end else begin
            if (tx_push) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp        <= tx_wp + 2'd1;
            end

            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    tx_c    <= 6'd0;
                    tx_idx  <= 4'd0;
                    // frame: start(0), data LSB first, stop(1)
                    tx_sh   <= {1'b1, txmem[tx_rp], 1'b0};
                    txd_o   <= 1'b0;
                    tx_rp   <= tx_rp + 2'd1;
                end
            end else begin
                tx_c <= tx_c + 6'd1;
                if (tx_c == 6'd63) begin
                    if (tx_idx == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tx_idx <= tx_idx + 4'd1;
                        txd_o  <= tx_sh[tx_idx + 4'd1];
                    end
                end
            end

            if (tx_push && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_push && tx_pop)
                tx_cnt <= tx_cnt - 3'd1;
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxs1;
    logic       rxs;
    logic       rx_busy;
    logic [5:0] rx_c;
    logic [3:0] rx_idx;
    logic [7:0] rx_sh;
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push;

    assign rx_push = rx_busy && (rx_c == 6'd31) && (rx_idx == 4'd9) && rxs && (rx_cnt != 3'd4);

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1    <= 1'b1;
            rxs     <= 1'b1;
        end else begin
            rxs1    <= rxd_i;
            rxs     <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_c    <= 6'd0;
            rx_idx  <= 4'd0;
            rx_sh   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp        <= rx_wp + 2'd1;
            end

            if (rx_rd_i)
                rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_rd_i)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_rd_i)
                rx_cnt <= rx_cnt - 3'd1;

            if (!rx_busy) begin
                if (!rxs) begin
                    rx_busy <= 1'b1;
                    rx_c    <= 6'd0;
                    rx_idx  <= 4'd0;
                end
            end else begin
                rx_c <= rx_c + 6'd1;
                if (rx_c == 6'd31) begin
                    rx_idx <= rx_idx + 4'd1;
                    if (rx_idx == 4'd0) begin
                        // start bit centre: abandon if not low
                        if (rxs)
                            rx_busy <= 1'b0;
                    end else if (rx_idx <= 4'd8) begin
                        rx_sh <= {rxs, rx_sh[7:1]};
                    end else begin
                        // stop bit centre
                        rx_busy <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
