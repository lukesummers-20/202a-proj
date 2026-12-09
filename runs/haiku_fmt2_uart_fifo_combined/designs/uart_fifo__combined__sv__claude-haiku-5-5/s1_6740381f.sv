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
    logic [1:0] txw, txr;
    logic [2:0] txc;
    logic       txbusy;
    logic [5:0] txcnt;
    logic [3:0] txidx;
    logic [9:0] txframe;
    logic       tx_start;

    assign tx_start = !txbusy && !cts_i && (txc != 3'd0);

    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            txm[txw] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txw     <= 2'd0;
            txr     <= 2'd0;
            txc     <= 3'd0;
            txbusy  <= 1'b0;
            txcnt   <= 6'd0;
            txidx   <= 4'd0;
            txframe <= 10'h3FF;
        end else begin
            if (tx_wr_i)
                txw <= txw + 2'd1;

            if (tx_start) begin
                txframe <= {1'b1, txm[txr], 1'b0};
                txr     <= txr + 2'd1;
                txbusy  <= 1'b1;
                txidx   <= 4'd0;
                txcnt   <= 6'd0;
            end else if (txbusy) begin
                if (txcnt == 6'd63) begin
                    txcnt <= 6'd0;
                    if (txidx == 4'd9)
                        txbusy <= 1'b0;
                    else
                        txidx <= txidx + 4'd1;
                end else begin
                    txcnt <= txcnt + 6'd1;
                end
            end

            if (tx_wr_i && !tx_start)
                txc <= txc + 3'd1;
            else if (!tx_wr_i && tx_start)
                txc <= txc - 3'd1;
        end
    end

    always_comb begin
        txd_o = txbusy ? txframe[txidx] : 1'b1;
    end

    always_comb begin
        tx_full_o = (txc == 3'd4);
    end

    // ---------------- Receive side ----------------
    logic       rx_s1, rx_s2;
    logic       rbusy;
    logic [5:0] rcnt;
    logic [3:0] ridx;
    logic [7:0] rsh;
    logic       rpush;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1 <= 1'b1;
            rx_s2 <= 1'b1;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;
        end
    end

    assign rpush = rbusy && (rcnt == 6'd31) && (ridx == 4'd9) && rx_s2;

    always_ff @(posedge clk) begin
        if (rst) begin
            rbusy <= 1'b0;
            rcnt  <= 6'd0;
            ridx  <= 4'd0;
            rsh   <= 8'd0;
        end else begin
            if (!rbusy) begin
                if (!rx_s2) begin
                    rbusy <= 1'b1;
                    rcnt  <= 6'd0;
                    ridx  <= 4'd0;
                end
            end else begin
                if (rcnt == 6'd31) begin
                    if (ridx >= 4'd1 && ridx <= 4'd8)
                        rsh <= {rx_s2, rsh[7:1]};
                    if (ridx == 4'd9)
                        rbusy <= 1'b0;   // stop bit sampled, return to idle
                end
                if (rcnt == 6'd63) begin
                    rcnt <= 6'd0;
                    ridx <= ridx + 4'd1;
                end else begin
                    rcnt <= rcnt + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rxw, rxr;
    logic [2:0] rxc;
    logic       rx_push_ok;

    assign rx_push_ok = rpush && ((rxc != 3'd4) || rx_rd_i);

    always_ff @(posedge clk) begin
        if (rx_push_ok)
            rxm[rxw] <= rsh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxw <= 2'd0;
            rxr <= 2'd0;
            rxc <= 3'd0;
        end else begin
            if (rx_push_ok)
                rxw <= rxw + 2'd1;
            if (rx_rd_i && (rxc != 3'd0))
                rxr <= rxr + 2'd1;

            if (rx_push_ok && !(rx_rd_i && (rxc != 3'd0)))
                rxc <= rxc + 3'd1;
            else if (!rx_push_ok && rx_rd_i && (rxc != 3'd0))
                rxc <= rxc - 3'd1;
        end
    end

    always_comb begin
        rx_data_o  = rxm[rxr];
        rx_empty_o = (rxc == 3'd0);
        rts_o      = (rxc == 3'd4);
    end

endmodule
