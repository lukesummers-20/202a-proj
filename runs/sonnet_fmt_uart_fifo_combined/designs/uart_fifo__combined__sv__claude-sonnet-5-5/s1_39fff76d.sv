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

    // ---------------- TX ----------------
    logic [7:0] txmem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_bc;
    logic [3:0] tx_bi;
    logic [7:0] tx_sh;
    logic       tx_start;

    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_bc   <= 6'd0;
            tx_bi   <= 4'd0;
            tx_sh   <= 8'd0;
            txd_o   <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_wr_i && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_start)
                tx_cnt <= tx_cnt - 3'd1;

            if (tx_start) begin
                tx_rp   <= tx_rp + 2'd1;
                tx_sh   <= txmem[tx_rp];
                tx_busy <= 1'b1;
                tx_bc   <= 6'd0;
                tx_bi   <= 4'd0;
                txd_o   <= 1'b0;
            end else if (tx_busy) begin
                tx_bc <= tx_bc + 6'd1;
                if (tx_bc == 6'd63) begin
                    if (tx_bi == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tx_bi <= tx_bi + 4'd1;
                        if (tx_bi < 4'd8) begin
                            txd_o <= tx_sh[0];
                            tx_sh <= {1'b1, tx_sh[7:1]};
                        end else begin
                            txd_o <= 1'b1;
                        end
                    end
                end
            end
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_s1, rx_s2;
    logic       rx_busy;
    logic [5:0] rx_bc;
    logic [3:0] rx_bi;
    logic [7:0] rx_sh;
    logic       rx_push, rx_pop;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_data_o  = rxmem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_comb begin
        rx_push = 1'b0;
        if (rx_busy && rx_bi == 4'd9 && rx_bc == 6'd63 && rx_cnt != 3'd4)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1   <= 1'b1;
            rx_s2   <= 1'b1;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
            rx_busy <= 1'b0;
            rx_bc   <= 6'd0;
            rx_bi   <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;

            if (!rx_busy) begin
                if (!rx_s2) begin
                    rx_busy <= 1'b1;
                    rx_bc   <= 6'd0;
                    rx_bi   <= 4'd0;
                end
            end else begin
                if (rx_bi == 4'd0) begin
                    if (rx_bc == 6'd31) begin
                        rx_bc <= 6'd0;
                        if (rx_s2) rx_busy <= 1'b0; // false start
                        else       rx_bi <= 4'd1;
                    end else begin
                        rx_bc <= rx_bc + 6'd1;
                    end
                end else begin
                    if (rx_bc == 6'd63) begin
                        rx_bc <= 6'd0;
                        if (rx_bi == 4'd9) begin
                            rx_busy <= 1'b0;
                        end else begin
                            rx_sh <= {rx_s2, rx_sh[7:1]};
                            rx_bi <= rx_bi + 4'd1;
                        end
                    end else begin
                        rx_bc <= rx_bc + 6'd1;
                    end
                end
            end
        end
    end

endmodule
