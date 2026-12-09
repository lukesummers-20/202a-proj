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
    logic [7:0] txm [0:3];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_idx;
    logic [7:0] tx_sh;
    logic       tx_can, tx_last, tx_pop, tx_wr;

    assign tx_full_o = (tcnt == 3'd4);

    always_comb begin
        tx_can  = (tcnt != 3'd0) && !cts_i;
        tx_last = tx_busy && (tx_cnt == 6'd63) && (tx_idx == 4'd9);
        tx_pop  = tx_can && (!tx_busy || tx_last);
        tx_wr   = tx_wr_i && (tcnt != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            twp     <= 2'd0;
            trp     <= 2'd0;
            tcnt    <= 3'd0;
            tx_busy <= 1'b0;
            tx_cnt  <= 6'd0;
            tx_idx  <= 4'd0;
            tx_sh   <= 8'd0;
            txd_o   <= 1'b1;
        end else begin
            if (tx_wr) begin
                txm[twp] <= tx_data_i;
                twp      <= twp + 2'd1;
            end
            if (tx_pop) begin
                trp <= trp + 2'd1;
            end
            case ({tx_wr, tx_pop})
                2'b10:   tcnt <= tcnt + 3'd1;
                2'b01:   tcnt <= tcnt - 3'd1;
                default: tcnt <= tcnt;
            endcase

            if (tx_pop) begin
                tx_busy <= 1'b1;
                txd_o   <= 1'b0;          // start bit
                tx_cnt  <= 6'd0;
                tx_idx  <= 4'd0;
                tx_sh   <= txm[trp];
            end else if (tx_busy) begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_idx == 4'd9) begin
                        tx_busy <= 1'b0;  // stop bit finished
                        txd_o   <= 1'b1;
                    end else begin
                        tx_idx <= tx_idx + 4'd1;
                        if (tx_idx < 4'd8) begin
                            txd_o <= tx_sh[0];
                            tx_sh <= {1'b0, tx_sh[7:1]};
                        end else begin
                            txd_o <= 1'b1; // stop bit
                        end
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;
    logic       rxd_d;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_idx;
    logic [7:0] rx_sh;
    logic       rx_push, rx_pop;

    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);
    assign rx_data_o  = rxm[rrp];

    always_comb begin
        rx_push = rx_busy && (rx_cnt == 6'd31) && (rx_idx == 4'd9) && (rcnt != 3'd4);
        rx_pop  = rx_rd_i && (rcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp     <= 2'd0;
            rrp     <= 2'd0;
            rcnt    <= 3'd0;
            rxd_d   <= 1'b1;
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_idx  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            rxd_d <= rxd_i;

            if (rx_push) begin
                rxm[rwp] <= rx_sh;
                rwp      <= rwp + 2'd1;
            end
            if (rx_pop) begin
                rrp <= rrp + 2'd1;
            end
            case ({rx_push, rx_pop})
                2'b10:   rcnt <= rcnt + 3'd1;
                2'b01:   rcnt <= rcnt - 3'd1;
                default: rcnt <= rcnt;
            endcase

            if (!rx_busy) begin
                if (rxd_d && !rxd_i) begin   // falling edge: start bit
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_idx  <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= 6'd0;
                    rx_idx <= rx_idx + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end

                if (rx_cnt == 6'd31) begin   // middle of current bit
                    if (rx_idx == 4'd0) begin
                        if (rxd_i) rx_busy <= 1'b0;  // false start
                    end else if (rx_idx <= 4'd8) begin
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                    end else begin
                        rx_busy <= 1'b0;             // stop bit sampled, frame done
                    end
                end
            end
        end
    end

endmodule
