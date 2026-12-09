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

    // ------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------
    logic [7:0] txmem [0:3];
    logic [1:0] twp, trp;
    logic [2:0] tcount;
    logic       tbusy;
    logic [3:0] tbit;      // 0 = start, 1..8 = data, 9 = stop
    logic [5:0] tcnt;      // clk cycles within current bit
    logic [7:0] tsh;
    logic       twr;
    logic       tstart;

    assign twr    = tx_wr_i && (tcount != 3'd4);
    assign tstart = !tbusy && (tcount != 3'd0) && !cts_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            twp    <= 2'd0;
            trp    <= 2'd0;
            tcount <= 3'd0;
            tbusy  <= 1'b0;
            tbit   <= 4'd0;
            tcnt   <= 6'd0;
            tsh    <= 8'd0;
        end else begin
            if (twr) begin
                txmem[twp] <= tx_data_i;
                twp        <= twp + 2'd1;
            end
            if (tstart) begin
                tsh   <= txmem[trp];
                trp   <= trp + 2'd1;
                tbusy <= 1'b1;
                tbit  <= 4'd0;
                tcnt  <= 6'd0;
            end else if (tbusy) begin
                if (tcnt == 6'd63) begin
                    tcnt <= 6'd0;
                    if (tbit == 4'd9)
                        tbusy <= 1'b0;
                    else
                        tbit <= tbit + 4'd1;
                end else begin
                    tcnt <= tcnt + 6'd1;
                end
            end
            if (twr && !tstart)
                tcount <= tcount + 3'd1;
            else if (!twr && tstart)
                tcount <= tcount - 3'd1;
            else if (twr && tstart)
                tcount <= tcount;
        end
    end

    logic [2:0] tsel;
    always_comb begin
        tsel = tbit[2:0] - 3'd1;
        if (!tbusy)
            txd_o = 1'b1;
        else if (tbit == 4'd0)
            txd_o = 1'b0;
        else if (tbit == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tsh[tsel];
    end

    assign tx_full_o = (tcount == 3'd4);

    // ------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------
    logic       rxs1, rxs2;
    logic [7:0] rxmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcount;
    logic       rbusy;
    logic [3:0] rbit;
    logic [5:0] rcnt;
    logic [7:0] rsh;
    logic       rpush;
    logic       rpop;
    logic       rstore;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs2 <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;
        end
    end

    // stop bit sampled at mid-bit -> store byte
    always_comb begin
        rpush  = rbusy && (rcnt == 6'd31) && (rbit == 4'd9) && rxs2;
        rstore = rpush && (rcount != 3'd4);
        rpop   = rx_rd_i && (rcount != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcount <= 3'd0;
            rbusy  <= 1'b0;
            rbit   <= 4'd0;
            rcnt   <= 6'd0;
            rsh    <= 8'd0;
        end else begin
            if (rstore) begin
                rxmem[rwp] <= rsh;
                rwp        <= rwp + 2'd1;
            end
            if (rpop)
                rrp <= rrp + 2'd1;
            if (rstore && !rpop)
                rcount <= rcount + 3'd1;
            else if (!rstore && rpop)
                rcount <= rcount - 3'd1;

            if (!rbusy) begin
                if (!rxs2) begin
                    rbusy <= 1'b1;
                    rbit  <= 4'd0;
                    rcnt  <= 6'd0;
                end
            end else begin
                if (rcnt == 6'd63) begin
                    rcnt <= 6'd0;
                    rbit <= rbit + 4'd1;
                end else begin
                    rcnt <= rcnt + 6'd1;
                end

                if (rcnt == 6'd31) begin
                    if (rbit == 4'd0) begin
                        if (rxs2)          // glitch, abort
                            rbusy <= 1'b0;
                    end else if (rbit <= 4'd8) begin
                        rsh <= {rxs2, rsh[7:1]};
                    end else begin         // stop bit
                        rbusy <= 1'b0;
                    end
                end
            end
        end
    end

    assign rx_data_o  = rxmem[rrp];
    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = (rcount == 3'd4);

endmodule
