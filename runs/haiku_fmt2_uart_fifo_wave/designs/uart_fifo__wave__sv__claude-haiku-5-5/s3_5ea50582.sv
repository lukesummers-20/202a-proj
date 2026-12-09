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
    logic [2:0] tcnt;
    logic       tbusy;
    logic [3:0] tbit;
    logic [5:0] tcyc;
    logic [7:0] tsh;
    logic       txd;
    logic       tpush, can_start;

    assign tpush     = tx_wr_i && (tcnt != 3'd4);
    assign can_start = (!tbusy || ((tcyc == 6'd63) && (tbit == 4'd9))) &&
                       (tcnt != 3'd0) && !cts_i;

    always_comb begin
        tx_full_o = (tcnt == 3'd4);
        txd_o     = txd;
    end

    always_ff @(posedge clk) begin
        if (tpush) begin
            tmem[twr] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            twr   <= 2'd0;
            trd   <= 2'd0;
            tcnt  <= 3'd0;
            tbusy <= 1'b0;
            tbit  <= 4'd0;
            tcyc  <= 6'd0;
            tsh   <= 8'd0;
            txd   <= 1'b1;
        end else begin
            // FIFO pointers and count
            if (tpush) twr <= twr + 2'd1;
            if (can_start) trd <= trd + 2'd1;
            if (tpush && !can_start) tcnt <= tcnt + 3'd1;
            else if (!tpush && can_start) tcnt <= tcnt - 3'd1;

            // Frame sequencing
            if (tbusy && (tcyc != 6'd63)) begin
                tcyc <= tcyc + 6'd1;
            end else if (tbusy && (tbit != 4'd9)) begin
                tcyc <= 6'd0;
                tbit <= tbit + 4'd1;
                txd  <= (tbit == 4'd8) ? 1'b1 : tsh[tbit[2:0]];
            end else begin
                tcyc <= 6'd0;
                if (can_start) begin
                    tbusy <= 1'b1;
                    tbit  <= 4'd0;
                    txd   <= 1'b0;
                    tsh   <= tmem[trd];
                end else begin
                    tbusy <= 1'b0;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rmem [0:3];
    logic [1:0] rwr, rrd;
    logic [2:0] rcount;
    logic       rbusy;
    logic [3:0] rbit;
    logic [5:0] rcnt;
    logic [7:0] rsh;
    logic       rpush, rpop;

    assign rpop = rx_rd_i && (rcount != 3'd0);

    always_comb begin
        rx_empty_o = (rcount == 3'd0);
        rts_o      = (rcount == 3'd4);
        rx_data_o  = rmem[rrd];
    end

    // Receiver frame engine: samples each bit at its middle
    logic sample_now;
    assign sample_now = rbusy && (rcnt == 6'd31);
    assign rpush = sample_now && (rbit == 4'd9) && rxd_i && (rcount != 3'd4);

    always_ff @(posedge clk) begin
        if (rpush) begin
            rmem[rwr] <= rsh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rwr    <= 2'd0;
            rrd    <= 2'd0;
            rcount <= 3'd0;
            rbusy  <= 1'b0;
            rbit   <= 4'd0;
            rcnt   <= 6'd0;
            rsh    <= 8'd0;
        end else begin
            // FIFO pointers and count
            if (rpush) rwr <= rwr + 2'd1;
            if (rpop)  rrd <= rrd + 2'd1;
            if (rpush && !rpop) rcount <= rcount + 3'd1;
            else if (!rpush && rpop) rcount <= rcount - 3'd1;

            // Frame reception
            if (!rbusy) begin
                if (!rxd_i) begin
                    rbusy <= 1'b1;
                    rbit  <= 4'd0;
                    rcnt  <= 6'd1;
                end
            end else begin
                if (rcnt == 6'd31) begin
                    if (rbit == 4'd0) begin
                        if (rxd_i) rbusy <= 1'b0;          // false start
                    end else if (rbit <= 4'd8) begin
                        rsh <= {rxd_i, rsh[7:1]};
                    end else begin
                        rbusy <= 1'b0;                     // stop bit sampled
                    end
                end
                if (rcnt == 6'd63) begin
                    rcnt <= 6'd0;
                    rbit <= rbit + 4'd1;
                end else begin
                    rcnt <= rcnt + 6'd1;
                end
            end
        end
    end

endmodule
