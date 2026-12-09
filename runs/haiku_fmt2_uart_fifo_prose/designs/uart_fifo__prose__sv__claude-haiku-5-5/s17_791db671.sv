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
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       txd_r;

    logic       tx_push, tx_pop;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;
    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop    = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
            txd_r   <= 1'b1;
        end else begin
            // FIFO bookkeeping
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) begin
                tx_rp <= tx_rp + 2'd1;
            end
            if (tx_push && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_push && tx_pop)
                tx_cnt <= tx_cnt - 3'd1;

            // Frame generation
            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    txd_r   <= 1'b0;       // start bit
                    tx_tick <= 6'd0;
                    tx_bit  <= 4'd0;
                    tx_sh   <= tx_mem[tx_rp];
                end
            end else if (tx_tick == 6'd63) begin
                tx_tick <= 6'd0;
                if (tx_bit == 4'd9) begin
                    tx_busy <= 1'b0;       // stop bit done, txd stays 1
                    txd_r   <= 1'b1;
                end else begin
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit <= 4'd7) begin
                        txd_r <= tx_sh[0];
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end else begin
                        txd_r <= 1'b1;     // stop bit
                    end
                end
            end else begin
                tx_tick <= tx_tick + 6'd1;
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rxq;
    logic       rx_busy;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_done;

    logic       rx_push, rx_pop;

    assign rx_push    = rx_done && (rx_cnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxq     <= 1'b1;
            rx_busy <= 1'b0;
            rx_tick <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
            rx_done <= 1'b0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            rxq     <= rxd_i;
            rx_done <= 1'b0;

            // FIFO bookkeeping
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;

            // Frame reception
            if (!rx_busy) begin
                if (!rxq) begin
                    rx_busy <= 1'b1;
                    rx_tick <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else if (rx_tick == 6'd31) begin
                rx_tick <= rx_tick + 6'd1;
                if (rx_bit == 4'd0) begin
                    // verify start bit still low, else false start
                    if (rxq)
                        rx_busy <= 1'b0;
                end else if (rx_bit <= 4'd8) begin
                    rx_sh <= {rxq, rx_sh[7:1]};
                end else begin
                    // stop bit sampled: finish frame
                    rx_busy <= 1'b0;
                    rx_done <= 1'b1;
                end
            end else if (rx_tick == 6'd63) begin
                rx_tick <= 6'd0;
                rx_bit  <= rx_bit + 4'd1;
            end else begin
                rx_tick <= rx_tick + 6'd1;
            end
        end
    end

endmodule
