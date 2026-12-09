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
    logic [7:0] txm [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [9:0] tx_frame;
    logic       tx_pop;

    assign tx_pop    = !tx_busy && !cts_i && (txcnt != 3'd0);
    assign txd_o     = tx_busy ? tx_frame[tx_bit] : 1'b1;
    assign tx_full_o = (txcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp     <= 2'd0;
            txrp     <= 2'd0;
            txcnt    <= 3'd0;
            tx_busy  <= 1'b0;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txm[txwp] <= tx_data_i;
                txwp      <= txwp + 2'd1;
            end

            if (tx_busy) begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_bit == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end else if (tx_pop) begin
                tx_busy  <= 1'b1;
                tx_bit   <= 4'd0;
                tx_cnt   <= 6'd0;
                tx_frame <= {1'b1, txm[txrp], 1'b0};
                txrp     <= txrp + 2'd1;
            end

            if (tx_wr_i && !tx_pop)
                txcnt <= txcnt + 3'd1;
            else if (!tx_wr_i && tx_pop)
                txcnt <= txcnt - 3'd1;
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxd_s1, rxd_s2;
    logic [7:0] rxm [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rxcnt;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;
    logic       rx_pop;

    assign rx_push    = rx_busy && (rx_cnt == 6'd31) && (rx_bit == 4'd9) && rxd_s2 && (rxcnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rxcnt != 3'd0);
    assign rx_data_o  = rxm[rrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

    // Input synchroniser
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s2 <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp     <= 2'd0;
            rrp     <= 2'd0;
            rxcnt   <= 3'd0;
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            if (!rx_busy) begin
                if (!rxd_s2) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end

                if (rx_cnt == 6'd31) begin
                    case (rx_bit)
                        4'd0: begin
                            // start bit check; abort on false start
                            if (rxd_s2)
                                rx_busy <= 1'b0;
                        end
                        4'd1, 4'd2, 4'd3, 4'd4,
                        4'd5, 4'd6, 4'd7, 4'd8: begin
                            rx_sh <= {rxd_s2, rx_sh[7:1]};
                        end
                        4'd9: begin
                            rx_busy <= 1'b0;
                        end
                        default: rx_busy <= 1'b0;
                    endcase
                end
            end

            if (rx_push) begin
                rxm[rwp] <= rx_sh;
                rwp      <= rwp + 2'd1;
            end

            if (rx_pop)
                rrp <= rrp + 2'd1;

            if (rx_push && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (!rx_push && rx_pop)
                rxcnt <= rxcnt - 3'd1;
        end
    end

endmodule
