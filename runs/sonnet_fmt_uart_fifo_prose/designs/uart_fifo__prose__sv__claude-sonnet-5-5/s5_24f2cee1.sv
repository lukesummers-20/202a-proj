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
    logic [7:0] txm [0:3];
    logic [1:0] t_wp, t_rp;
    logic [2:0] t_cnt;

    // ---------------- TX engine ----------------
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_idx;
    logic [8:0] tx_sh;
    logic       txd_r;

    logic tx_start, tx_wr_do;
    always_comb begin
        tx_start = !tx_busy && !cts_i && (t_cnt != 3'd0);
        tx_wr_do = tx_wr_i && (t_cnt != 3'd4 || tx_start);
    end

    assign tx_full_o = (t_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            t_wp    <= 2'd0;
            t_rp    <= 2'd0;
            t_cnt   <= 3'd0;
            tx_busy <= 1'b0;
            tx_cnt  <= 6'd0;
            tx_idx  <= 4'd0;
            tx_sh   <= 9'h1FF;
            txd_r   <= 1'b1;
        end else begin
            if (tx_wr_do) begin
                txm[t_wp] <= tx_data_i;
                t_wp      <= t_wp + 2'd1;
            end
            if (tx_start) t_rp <= t_rp + 2'd1;
            t_cnt <= t_cnt + {2'b00, tx_wr_do} - {2'b00, tx_start};

            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_cnt  <= 6'd0;
                tx_idx  <= 4'd0;
                tx_sh   <= {1'b1, txm[t_rp]};
                txd_r   <= 1'b0;
            end else if (tx_busy) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    if (tx_idx == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        txd_r  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[8:1]};
                        tx_idx <= tx_idx + 4'd1;
                    end
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] r_wp, r_rp;
    logic [2:0] r_cnt;

    assign rx_data_o  = rxm[r_rp];
    assign rx_empty_o = (r_cnt == 3'd0);
    assign rts_o      = (r_cnt == 3'd4);

    // ---------------- RX engine ----------------
    logic       rx_s;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_idx;
    logic [7:0] rx_sh;

    logic rx_push, rx_pop;
    always_comb begin
        rx_push = rx_busy && (rx_cnt == 6'd31) && (rx_idx == 4'd9) && (r_cnt != 3'd4);
        rx_pop  = rx_rd_i && (r_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s    <= 1'b1;
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_idx  <= 4'd0;
            rx_sh   <= 8'd0;
            r_wp    <= 2'd0;
            r_rp    <= 2'd0;
            r_cnt   <= 3'd0;
        end else begin
            rx_s <= rxd_i;

            if (rx_push) begin
                rxm[r_wp] <= rx_sh;
                r_wp      <= r_wp + 2'd1;
            end
            if (rx_pop) r_rp <= r_rp + 2'd1;
            r_cnt <= r_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (!rx_busy) begin
                if (!rx_s) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_idx  <= 4'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
                if (rx_cnt == 6'd31) begin
                    if (rx_idx == 4'd0) begin
                        if (rx_s) rx_busy <= 1'b0; // false start
                        rx_idx <= 4'd1;
                    end else if (rx_idx == 4'd9) begin
                        rx_busy <= 1'b0;
                    end else begin
                        rx_sh  <= {rx_s, rx_sh[7:1]};
                        rx_idx <= rx_idx + 4'd1;
                    end
                end
            end
        end
    end

endmodule
