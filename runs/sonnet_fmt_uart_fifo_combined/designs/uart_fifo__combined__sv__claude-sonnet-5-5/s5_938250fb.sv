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

    // ---------------- TX FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wptr, tx_rptr;
    logic [2:0] tx_cnt;

    // ---------------- TX engine ----------------
    logic       tx_busy;
    logic [5:0] tx_clk;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       txd_r;

    logic tx_start;
    assign tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr <= 2'd0;
            tx_rptr <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_clk  <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
            txd_r   <= 1'b1;
        end else begin
            // FIFO write
            if (tx_wr_i) begin
                tx_mem[tx_wptr] <= tx_data_i;
                tx_wptr <= tx_wptr + 2'd1;
            end
            if (tx_start) tx_rptr <= tx_rptr + 2'd1;
            case ({tx_wr_i, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            // transmitter
            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_clk  <= 6'd0;
                tx_bit  <= 4'd0;
                tx_sh   <= tx_mem[tx_rptr];
                txd_r   <= 1'b0;
            end else if (tx_busy) begin
                if (tx_clk == 6'd63) begin
                    tx_clk <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_r   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8) begin
                            txd_r <= 1'b1; // stop bit
                        end else begin
                            txd_r <= tx_sh[0];
                            tx_sh <= {1'b0, tx_sh[7:1]};
                        end
                    end
                end else begin
                    tx_clk <= tx_clk + 6'd1;
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wptr, rx_rptr;
    logic [2:0] rx_cnt;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rptr];

    // ---------------- RX engine ----------------
    logic       sync1, sync2;
    logic       rx_busy;
    logic [5:0] rx_clk;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_done;

    always_comb begin
        rx_done = rx_busy && (rx_bit == 4'd9) && (rx_clk == 6'd63);
    end

    logic rx_wr;
    assign rx_wr = rx_done && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            sync1   <= 1'b1;
            sync2   <= 1'b1;
            rx_busy <= 1'b0;
            rx_clk  <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
            rx_wptr <= 2'd0;
            rx_rptr <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            sync1 <= rxd_i;
            sync2 <= sync1;

            if (!rx_busy) begin
                if (!sync2) begin
                    rx_busy <= 1'b1;
                    rx_clk  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_bit == 4'd0) begin
                    if (rx_clk == 6'd31) begin
                        rx_clk <= 6'd0;
                        rx_bit <= 4'd1;
                        if (sync2) rx_busy <= 1'b0; // false start
                    end else begin
                        rx_clk <= rx_clk + 6'd1;
                    end
                end else begin
                    if (rx_clk == 6'd63) begin
                        rx_clk <= 6'd0;
                        if (rx_bit == 4'd9) begin
                            rx_busy <= 1'b0;
                        end else begin
                            rx_sh  <= {sync2, rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end else begin
                        rx_clk <= rx_clk + 6'd1;
                    end
                end
            end

            // RX FIFO
            if (rx_wr) begin
                rx_mem[rx_wptr] <= rx_sh;
                rx_wptr <= rx_wptr + 2'd1;
            end
            if (rx_rd_i) rx_rptr <= rx_rptr + 2'd1;
            case ({rx_wr, rx_rd_i})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
