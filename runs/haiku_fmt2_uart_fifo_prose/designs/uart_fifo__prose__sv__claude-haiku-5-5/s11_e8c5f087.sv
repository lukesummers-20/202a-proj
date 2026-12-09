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
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_tcnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    logic       tx_start;
    assign tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    assign tx_full_o = (tx_cnt == 3'd4);

    always_comb begin
        if (!tx_busy)
            txd_o = 1'b1;
        else if (tx_bit == 4'd0)
            txd_o = 1'b0;
        else if (tx_bit == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tx_sh[tx_bit - 4'd1];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tcnt <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end

            if (!tx_busy) begin
                if (tx_start) begin
                    tx_busy <= 1'b1;
                    tx_sh   <= tx_mem[tx_rp];
                    tx_rp   <= tx_rp + 2'd1;
                    tx_bit  <= 4'd0;
                    tx_tcnt <= 6'd0;
                end
            end else begin
                if (tx_tcnt == 6'd63) begin
                    tx_tcnt <= 6'd0;
                    if (tx_bit == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end else begin
                    tx_tcnt <= tx_tcnt + 6'd1;
                end
            end

            if (tx_wr_i && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_start)
                tx_cnt <= tx_cnt - 3'd1;
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    logic       rxd_d;
    logic       rx_busy;
    logic [5:0] rx_tcnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic       rx_detect;
    logic       rx_push;
    logic       rx_pop;

    assign rx_detect = rxd_d && !rxd_i && !rx_busy;
    assign rx_push   = rx_busy && (rx_tcnt == 6'd31) && (rx_bit == 4'd9) &&
                       rxd_i && (rx_cnt != 3'd4);
    assign rx_pop    = rx_rd_i;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_d   <= 1'b1;
            rx_busy <= 1'b0;
            rx_tcnt <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            rxd_d <= rxd_i;

            if (!rx_busy) begin
                if (rx_detect) begin
                    rx_busy <= 1'b1;
                    rx_tcnt <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                rx_tcnt <= rx_tcnt + 6'd1;
                if (rx_tcnt == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit check: abort if line is high
                        if (rxd_i)
                            rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh[rx_bit - 4'd1] <= rxd_i;
                    end else begin
                        // stop bit sample; frame done
                        rx_busy <= 1'b0;
                    end
                end
                if (rx_tcnt == 6'd63)
                    rx_bit <= rx_bit + 4'd1;
            end

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;
        end
    end

endmodule
