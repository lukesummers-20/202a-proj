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
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    logic       tbusy;
    logic [5:0] tcyc;
    logic [3:0] tbit;
    logic [7:0] tsh;
    logic       tstart;

    assign tstart    = !tbusy && !cts_i && (tcnt != 3'd0);
    assign tx_full_o = (tcnt == 3'd4);

    always_comb begin
        if (!tbusy)
            txd_o = 1'b1;
        else if (tbit == 4'd0)
            txd_o = 1'b0;
        else if (tbit == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tsh[tbit - 4'd1];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= 2'd0;
            trp   <= 2'd0;
            tcnt  <= 3'd0;
            tbusy <= 1'b0;
            tcyc  <= 6'd0;
            tbit  <= 4'd0;
            tsh   <= 8'd0;
        end else begin
            if (tx_wr_i) begin
                tmem[twp] <= tx_data_i;
                twp       <= twp + 2'd1;
            end

            if (tstart) begin
                tsh   <= tmem[trp];
                trp   <= trp + 2'd1;
                tbusy <= 1'b1;
                tcyc  <= 6'd0;
                tbit  <= 4'd0;
            end else if (tbusy) begin
                tcyc <= tcyc + 6'd1;
                if (tcyc == 6'd63) begin
                    if (tbit == 4'd9)
                        tbusy <= 1'b0;
                    else
                        tbit <= tbit + 4'd1;
                end
            end

            case ({tx_wr_i, tstart})
                2'b10:   tcnt <= tcnt + 3'd1;
                2'b01:   tcnt <= tcnt - 3'd1;
                default: tcnt <= tcnt;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;
    logic       rbusy;
    logic [5:0] rcyc;
    logic [3:0] rbit;
    logic [7:0] rsh;
    logic       rpush;
    logic       rpop;

    assign rpush        = rbusy && (rcyc == 6'd32) && (rbit == 4'd9);
    assign rpop         = rx_rd_i && (rcnt != 3'd0);
    assign rx_empty_o   = (rcnt == 3'd0);
    assign rts_o        = (rcnt == 3'd4);
    assign rx_data_o    = rmem[rrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            rcnt  <= 3'd0;
            rbusy <= 1'b0;
            rcyc  <= 6'd0;
            rbit  <= 4'd0;
            rsh   <= 8'd0;
        end else begin
            if (rpush && (rcnt != 3'd4)) begin
                rmem[rwp] <= rsh;
                rwp       <= rwp + 2'd1;
            end
            if (rpop)
                rrp <= rrp + 2'd1;

            case ({(rpush && (rcnt != 3'd4)), rpop})
                2'b10:   rcnt <= rcnt + 3'd1;
                2'b01:   rcnt <= rcnt - 3'd1;
                default: rcnt <= rcnt;
            endcase

            if (!rbusy) begin
                if (!rxd_i) begin
                    rbusy <= 1'b1;
                    rcyc  <= 6'd0;
                    rbit  <= 4'd0;
                end
            end else begin
                rcyc <= rcyc + 6'd1;
                if (rcyc == 6'd32) begin
                    if (rbit >= 4'd1 && rbit <= 4'd8)
                        rsh <= {rxd_i, rsh[7:1]};
                    if (rbit == 4'd9)
                        rbusy <= 1'b0;
                end
                if (rcyc == 6'd63)
                    rbit <= rbit + 4'd1;
            end
        end
    end

endmodule
