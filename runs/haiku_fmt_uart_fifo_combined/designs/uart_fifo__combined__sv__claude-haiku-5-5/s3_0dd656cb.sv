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
    logic [7:0] txmem [0:3];
    logic [1:0] twptr, trptr;
    logic [2:0] tcount;
    logic       tbusy;
    logic [5:0] tcyc;
    logic [3:0] tbit;
    logic [9:0] tsh;
    logic       tstart;

    always_comb begin
        tstart = !tbusy && !cts_i && (tcount != 3'd0);
        tx_full_o = (tcount == 3'd4);
        txd_o = tbusy ? tsh[0] : 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            twptr  <= 2'd0;
            trptr  <= 2'd0;
            tcount <= 3'd0;
            tbusy  <= 1'b0;
            tcyc   <= 6'd0;
            tbit   <= 4'd0;
            tsh    <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txmem[twptr] <= tx_data_i;
                twptr <= twptr + 2'd1;
            end

            if (tstart) begin
                trptr <= trptr + 2'd1;
                tbusy <= 1'b1;
                tcyc  <= 6'd0;
                tbit  <= 4'd0;
                tsh   <= {1'b1, txmem[trptr], 1'b0};
            end else if (tbusy) begin
                tcyc <= tcyc + 6'd1;
                if (tcyc == 6'd63) begin
                    if (tbit == 4'd9) begin
                        tbusy <= 1'b0;
                    end else begin
                        tbit <= tbit + 4'd1;
                        tsh  <= {1'b1, tsh[9:1]};
                    end
                end
            end

            if (tx_wr_i && !tstart)
                tcount <= tcount + 3'd1;
            else if (tstart && !tx_wr_i)
                tcount <= tcount - 3'd1;
        end
    end

    // ---------------- Receive side ----------------
    logic       rxd_s1, rxd_s2;
    logic       rbusy;
    logic [5:0] rcyc;
    logic [3:0] rbit;
    logic [7:0] rsh;
    logic [7:0] rxmem [0:3];
    logic [1:0] rwptr, rrptr;
    logic [2:0] rcount;
    logic       rpush;

    always_comb begin
        rpush      = rbusy && (rcyc == 6'd31) && (rbit == 4'd9) && (rcount != 3'd4);
        rx_empty_o = (rcount == 3'd0);
        rts_o      = (rcount == 3'd4);
        rx_data_o  = rxmem[rrptr];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1  <= 1'b1;
            rxd_s2  <= 1'b1;
            rbusy   <= 1'b0;
            rcyc    <= 6'd0;
            rbit    <= 4'd0;
            rsh     <= 8'd0;
            rwptr   <= 2'd0;
            rrptr   <= 2'd0;
            rcount  <= 3'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (!rbusy) begin
                if (!rxd_s2) begin
                    rbusy <= 1'b1;
                    rcyc  <= 6'd0;
                    rbit  <= 4'd0;
                end
            end else begin
                rcyc <= rcyc + 6'd1;
                if (rcyc == 6'd31) begin
                    if (rbit >= 4'd1 && rbit <= 4'd8)
                        rsh <= {rxd_s2, rsh[7:1]};
                    if (rbit == 4'd9)
                        rbusy <= 1'b0;
                end
                if (rcyc == 6'd63)
                    rbit <= rbit + 4'd1;
            end

            if (rpush) begin
                rxmem[rwptr] <= rsh;
                rwptr <= rwptr + 2'd1;
            end

            if (rx_rd_i)
                rrptr <= rrptr + 2'd1;

            if (rpush && !rx_rd_i)
                rcount <= rcount + 3'd1;
            else if (rx_rd_i && !rpush)
                rcount <= rcount - 3'd1;
        end
    end

endmodule
