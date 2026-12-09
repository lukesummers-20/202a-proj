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
    logic [1:0] twp, trp;
    logic [2:0] tcnt;          // number of bytes stored (not yet started)
    logic       tbusy;
    logic [5:0] tc;            // clock cycles within current bit
    logic [3:0] tidx;          // current bit index (0 = start, 9 = stop)
    logic [9:0] tsh;           // frame shift register, tsh[0] is line level

    logic tstart;
    assign tstart = !tbusy && !cts_i && (tcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= 2'd0;
            trp   <= 2'd0;
            tcnt  <= 3'd0;
            tbusy <= 1'b0;
            tc    <= 6'd0;
            tidx  <= 4'd0;
            tsh   <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txm[twp] <= tx_data_i;
                twp      <= twp + 2'd1;
            end

            if (tstart) begin
                trp   <= trp + 2'd1;
                tbusy <= 1'b1;
                tc    <= 6'd0;
                tidx  <= 4'd0;
                tsh   <= {1'b1, txm[trp], 1'b0};
            end else if (tbusy) begin
                tc <= tc + 6'd1;
                if (tc == 6'd63) begin
                    tsh  <= {1'b1, tsh[9:1]};
                    tidx <= tidx + 4'd1;
                    if (tidx == 4'd9)
                        tbusy <= 1'b0;
                end
            end

            case ({tx_wr_i, tstart})
                2'b10:   tcnt <= tcnt + 3'd1;
                2'b01:   tcnt <= tcnt - 3'd1;
                default: tcnt <= tcnt;
            endcase
        end
    end

    always_comb begin
        txd_o = tbusy ? tsh[0] : 1'b1;
    end

    assign tx_full_o = (tcnt == 3'd4);

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic rs1, rs2;            // synchronizer for asynchronous rxd_i
    logic       rbusy;
    logic [5:0] rc;            // cycles within current bit window
    logic [3:0] ridx;          // bit index (0 = start, 9 = stop)
    logic [7:0] rsh;           // received data shift register

    logic [7:0] rm [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;

    logic rstart;
    logic rpush;
    assign rstart = !rbusy && !rs2;
    assign rpush  = rbusy && (ridx == 4'd9) && (rc == 6'd31) && (rcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rs1   <= 1'b1;
            rs2   <= 1'b1;
            rbusy <= 1'b0;
            rc    <= 6'd0;
            ridx  <= 4'd0;
            rsh   <= 8'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            rcnt  <= 3'd0;
        end else begin
            rs1 <= rxd_i;
            rs2 <= rs1;

            if (rstart) begin
                rbusy <= 1'b1;
                rc    <= 6'd0;
                ridx  <= 4'd0;
            end else if (rbusy) begin
                rc <= rc + 6'd1;
                if (rc == 6'd31) begin
                    if (ridx >= 4'd1 && ridx <= 4'd8)
                        rsh <= {rs2, rsh[7:1]};
                    if (ridx == 4'd9)
                        rbusy <= 1'b0;
                end
                if (rc == 6'd63)
                    ridx <= ridx + 4'd1;
            end

            if (rpush) begin
                rm[rwp] <= rsh;
                rwp     <= rwp + 2'd1;
            end
            if (rx_rd_i)
                rrp <= rrp + 2'd1;

            case ({rpush, rx_rd_i})
                2'b10:   rcnt <= rcnt + 3'd1;
                2'b01:   rcnt <= rcnt - 3'd1;
                default: rcnt <= rcnt;
            endcase
        end
    end

    assign rx_data_o  = rm[rrp];
    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);

endmodule
