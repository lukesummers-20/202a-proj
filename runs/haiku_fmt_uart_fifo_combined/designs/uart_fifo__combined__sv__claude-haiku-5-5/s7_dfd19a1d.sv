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
    logic [7:0] txmem [0:3];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    logic       tbusy;
    logic [9:0] tcn;
    logic [7:0] tsh;
    logic       tstart;
    logic [3:0] tbidx;

    assign tx_full_o = (tcnt == 3'd4);
    assign tstart    = !tbusy && !cts_i && (tcnt != 3'd0);
    assign tbidx     = tcn[9:6];

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= '0;
            trp   <= '0;
            tcnt  <= '0;
            tbusy <= 1'b0;
            tcn   <= '0;
            tsh   <= '0;
        end else begin
            if (tx_wr_i) begin
                txmem[twp] <= tx_data_i;
                twp        <= twp + 2'd1;
            end
            if (tstart) begin
                tbusy <= 1'b1;
                tcn   <= '0;
                tsh   <= txmem[trp];
                trp   <= trp + 2'd1;
            end else if (tbusy) begin
                if (tcn == 10'd639) begin
                    tbusy <= 1'b0;
                    tcn   <= '0;
                end else begin
                    tcn <= tcn + 10'd1;
                end
            end
            tcnt <= tcnt + {2'b00, tx_wr_i} - {2'b00, tstart};
        end
    end

    always_comb begin
        if (!tbusy) begin
            txd_o = 1'b1;
        end else if (tbidx == 4'd0) begin
            txd_o = 1'b0;
        end else if (tbidx == 4'd9) begin
            txd_o = 1'b1;
        end else if (tbidx >= 4'd1 && tbidx <= 4'd8) begin
            txd_o = tsh[tbidx - 4'd1];
        end else begin
            txd_o = 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;
    logic       rbusy;
    logic [9:0] rcn;
    logic [7:0] rsh;
    logic       rs1, rs;
    logic       rpush;
    logic       rsample;

    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);
    assign rx_data_o  = rxmem[rrp];

    assign rpush   = rbusy && (rcn == 10'd608) && (rcnt != 3'd4);
    assign rsample = rbusy && (rcn[5:0] == 6'd32) && (rcn[9:6] >= 4'd1) && (rcn[9:6] <= 4'd8);

    always_ff @(posedge clk) begin
        if (rst) begin
            rs1  <= 1'b1;
            rs   <= 1'b1;
            rwp  <= '0;
            rrp  <= '0;
            rcnt <= '0;
            rbusy <= 1'b0;
            rcn  <= '0;
            rsh  <= '0;
        end else begin
            rs1 <= rxd_i;
            rs  <= rs1;

            if (rpush) begin
                rxmem[rwp] <= rsh;
                rwp        <= rwp + 2'd1;
            end
            if (rx_rd_i) begin
                rrp <= rrp + 2'd1;
            end
            rcnt <= rcnt + {2'b00, rpush} - {2'b00, rx_rd_i};

            if (rsample) begin
                rsh <= {rs, rsh[7:1]};
            end

            if (!rbusy) begin
                if (!rs) begin
                    rbusy <= 1'b1;
                    rcn   <= '0;
                end
            end else begin
                rcn <= rcn + 10'd1;
                if (rcn == 10'd608) begin
                    rbusy <= 1'b0;
                end
            end
        end
    end

endmodule
