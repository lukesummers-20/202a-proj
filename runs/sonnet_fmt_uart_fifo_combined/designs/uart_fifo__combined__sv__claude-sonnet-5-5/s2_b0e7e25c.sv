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
    logic [1:0] twr, trd;
    logic [2:0] tcount;
    logic       tbusy;
    logic [5:0] tcnt;
    logic [3:0] tbidx;
    logic [7:0] tsh;
    logic       txd_r;

    logic tx_start;
    assign tx_start  = !tbusy && !cts_i && (tcount != 3'd0);
    assign tx_full_o = (tcount == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            twr    <= 2'd0;
            trd    <= 2'd0;
            tcount <= 3'd0;
            tbusy  <= 1'b0;
            tcnt   <= 6'd0;
            tbidx  <= 4'd0;
            tsh    <= 8'd0;
            txd_r  <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txmem[twr] <= tx_data_i;
                twr        <= twr + 2'd1;
            end
            tcount <= tcount + {2'b0, tx_wr_i} - {2'b0, tx_start};

            if (tx_start) begin
                tbusy <= 1'b1;
                tcnt  <= 6'd0;
                tbidx <= 4'd0;
                tsh   <= txmem[trd];
                txd_r <= 1'b0;
                trd   <= trd + 2'd1;
            end else if (tbusy) begin
                tcnt <= tcnt + 6'd1;
                if (tcnt == 6'd63) begin
                    if (tbidx == 4'd9) begin
                        tbusy <= 1'b0;
                    end else begin
                        tbidx <= tbidx + 4'd1;
                        if (tbidx == 4'd8) begin
                            txd_r <= 1'b1;
                        end else begin
                            txd_r <= tsh[0];
                            tsh   <= {1'b0, tsh[7:1]};
                        end
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rwr, rrd;
    logic [2:0] rcount;
    logic       rs1, rs2;
    logic       ract;
    logic [5:0] rcnt;
    logic [3:0] rbidx;
    logic [7:0] rsh;

    logic rx_push;
    logic rx_pop;
    assign rx_pop     = rx_rd_i && (rcount != 3'd0);
    assign rx_push    = ract && (rcnt == 6'd31) && (rbidx == 4'd9) && (rcount != 3'd4);
    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = (rcount == 3'd4);
    assign rx_data_o  = rxmem[rrd];

    always_ff @(posedge clk) begin
        if (rst) begin
            rwr    <= 2'd0;
            rrd    <= 2'd0;
            rcount <= 3'd0;
            rs1    <= 1'b1;
            rs2    <= 1'b1;
            ract   <= 1'b0;
            rcnt   <= 6'd0;
            rbidx  <= 4'd0;
            rsh    <= 8'd0;
        end else begin
            rs1 <= rxd_i;
            rs2 <= rs1;

            if (rx_push) begin
                rxmem[rwr] <= rsh;
                rwr        <= rwr + 2'd1;
            end
            if (rx_pop) rrd <= rrd + 2'd1;
            rcount <= rcount + {2'b0, rx_push} - {2'b0, rx_pop};

            if (!ract) begin
                if (!rs2) begin
                    ract  <= 1'b1;
                    rcnt  <= 6'd0;
                    rbidx <= 4'd0;
                end
            end else begin
                rcnt <= rcnt + 6'd1;
                if (rcnt == 6'd31) begin
                    if (rbidx == 4'd9) begin
                        ract <= 1'b0;
                    end else begin
                        rbidx <= rbidx + 4'd1;
                        if (rbidx != 4'd0)
                            rsh <= {rs2, rsh[7:1]};
                    end
                end
            end
        end
    end

endmodule
