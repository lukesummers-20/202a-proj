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
    logic [7:0] txm [4];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    logic       tbusy;
    logic [3:0] tbit;
    logic [5:0] tclk;
    logic [7:0] tcur;
    logic       txd_r;

    logic       tx_wr;
    logic       tx_start;

    assign tx_full_o = (tcnt == 3'd4);
    assign txd_o     = txd_r;
    assign tx_wr     = tx_wr_i && (tcnt != 3'd4);
    assign tx_start  = !tbusy && !cts_i && (tcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= 2'd0;
            trp   <= 2'd0;
            tcnt  <= 3'd0;
            tbusy <= 1'b0;
            tbit  <= 4'd0;
            tclk  <= 6'd0;
            tcur  <= 8'd0;
            txd_r <= 1'b1;
        end else begin
            if (tx_wr) begin
                txm[twp] <= tx_data_i;
                twp      <= twp + 2'd1;
            end
            tcnt <= tcnt + {2'b00, tx_wr} - {2'b00, tx_start};

            if (tx_start) begin
                trp   <= trp + 2'd1;
                tcur  <= txm[trp];
                txd_r <= 1'b0;
                tbusy <= 1'b1;
                tbit  <= 4'd0;
                tclk  <= 6'd0;
            end else if (tbusy) begin
                tclk <= tclk + 6'd1;
                if (tclk == 6'd63) begin
                    if (tbit == 4'd8) begin
                        txd_r <= 1'b1;          // stop bit
                        tbit  <= 4'd9;
                    end else if (tbit == 4'd9) begin
                        tbusy <= 1'b0;          // frame done
                        txd_r <= 1'b1;
                    end else begin
                        txd_r <= tcur[tbit[2:0]];
                        tbit  <= tbit + 4'd1;
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxm [4];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;
    logic       rbusy;
    logic [3:0] rbit;
    logic [5:0] rclk;
    logic [7:0] rsh;

    logic       rx_push;
    logic       rx_pop;

    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);
    assign rx_data_o  = rxm[rrp];
    assign rx_pop     = rx_rd_i && (rcnt != 3'd0);
    assign rx_push    = rbusy && (rclk == 6'd31) && (rbit == 4'd9) && rxd_i && (rcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            rcnt  <= 3'd0;
            rbusy <= 1'b0;
            rbit  <= 4'd0;
            rclk  <= 6'd0;
            rsh   <= 8'd0;
        end else begin
            if (rx_push) begin
                rxm[rwp] <= rsh;
                rwp      <= rwp + 2'd1;
            end
            if (rx_pop) begin
                rrp <= rrp + 2'd1;
            end
            rcnt <= rcnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (!rbusy) begin
                if (!rxd_i) begin
                    rbusy <= 1'b1;
                    rbit  <= 4'd0;
                    rclk  <= 6'd0;
                end
            end else begin
                rclk <= rclk + 6'd1;
                if (rclk == 6'd31) begin
                    if (rbit == 4'd0) begin
                        // mid start bit: abort if line went high (false start)
                        if (rxd_i)
                            rbusy <= 1'b0;
                        else
                            rbit <= 4'd1;
                    end else if (rbit <= 4'd8) begin
                        rsh[rbit[2:0] - 3'd1] <= rxd_i;
                        rbit <= rbit + 4'd1;
                    end else begin
                        // stop bit sampled (stored above if valid)
                        rbusy <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
