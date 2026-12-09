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
    logic [7:0] tmem [0:3];
    logic [1:0] twr, trd;
    logic [2:0] tcount;
    logic       tbusy;
    logic [5:0] tcnt;
    logic [3:0] tidx;
    logic [7:0] tsr;
    logic       tstart;

    assign tstart    = !tbusy && (tcount != 3'd0) && !cts_i;
    assign tx_full_o = (tcount == 3'd4);

    always_ff @(posedge clk) begin
        if (tx_wr_i)
            tmem[twr] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            twr    <= 2'd0;
            trd    <= 2'd0;
            tcount <= 3'd0;
            tbusy  <= 1'b0;
            txd_o  <= 1'b1;
            tcnt   <= 6'd0;
            tidx   <= 4'd0;
            tsr    <= 8'd0;
        end else begin
            if (tx_wr_i)
                twr <= twr + 2'd1;

            if (tx_wr_i && !tstart)
                tcount <= tcount + 3'd1;
            else if (!tx_wr_i && tstart)
                tcount <= tcount - 3'd1;

            if (tstart) begin
                trd   <= trd + 2'd1;
                tbusy <= 1'b1;
                txd_o <= 1'b0;          // start bit
                tcnt  <= 6'd0;
                tidx  <= 4'd0;
                tsr   <= tmem[trd];
            end else if (tbusy) begin
                if (tcnt == 6'd63) begin
                    tcnt <= 6'd0;
                    if (tidx == 4'd9) begin
                        tbusy <= 1'b0;
                        txd_o <= 1'b1;
                    end else begin
                        tidx <= tidx + 4'd1;
                        if (tidx == 4'd8) begin
                            txd_o <= 1'b1;          // stop bit
                        end else begin
                            txd_o <= tsr[0];        // data bit
                            tsr   <= {1'b0, tsr[7:1]};
                        end
                    end
                end else begin
                    tcnt <= tcnt + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rmem [0:3];
    logic [1:0] rwr, rrd;
    logic [2:0] rcount;
    logic       rs1, rs2, rs3;
    logic       rbusy;
    logic [9:0] rcnt;
    logic [7:0] rsr;
    logic       rpush;

    assign rpush      = rbusy && (rcnt[5:0] == 6'd32) && (rcnt[9:6] == 4'd9) && (rcount != 3'd4);
    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = (rcount == 3'd4);
    assign rx_data_o  = rmem[rrd];

    always_ff @(posedge clk) begin
        if (rpush)
            rmem[rwr] <= rsr;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rs1    <= 1'b1;
            rs2    <= 1'b1;
            rs3    <= 1'b1;
            rwr    <= 2'd0;
            rrd    <= 2'd0;
            rcount <= 3'd0;
            rbusy  <= 1'b0;
            rcnt   <= 10'd0;
            rsr    <= 8'd0;
        end else begin
            rs1 <= rxd_i;
            rs2 <= rs1;
            rs3 <= rs2;

            if (rpush)
                rwr <= rwr + 2'd1;
            if (rx_rd_i)
                rrd <= rrd + 2'd1;

            if (rpush && !rx_rd_i)
                rcount <= rcount + 3'd1;
            else if (!rpush && rx_rd_i)
                rcount <= rcount - 3'd1;

            if (!rbusy) begin
                if (rs3 && !rs2) begin
                    rbusy <= 1'b1;
                    rcnt  <= 10'd0;
                end
            end else begin
                rcnt <= rcnt + 10'd1;
                if (rcnt[5:0] == 6'd32) begin
                    if (rcnt[9:6] == 4'd0) begin
                        // start bit sample: abort on false start
                        if (rs2)
                            rbusy <= 1'b0;
                    end else if (rcnt[9:6] <= 4'd8) begin
                        // data bit sample, LSB first
                        rsr <= {rs2, rsr[7:1]};
                    end else begin
                        // stop bit sample: frame complete
                        rbusy <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
