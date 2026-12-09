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
    logic [7:0] txmem [4];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    logic       tbusy;
    logic [5:0] tcyc;
    logic [3:0] tbit;
    logic [7:0] tsh;
    logic       txd_r;
    logic       tx_pop;

    assign tx_pop    = !tbusy && !cts_i && (tcnt != 3'd0);
    assign txd_o     = txd_r;
    assign tx_full_o = (tcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= '0;
            trp   <= '0;
            tcnt  <= '0;
            tbusy <= 1'b0;
            tcyc  <= '0;
            tbit  <= '0;
            tsh   <= '0;
            txd_r <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txmem[twp] <= tx_data_i;
                twp        <= twp + 2'd1;
            end
            tcnt <= tcnt + {2'b00, tx_wr_i} - {2'b00, tx_pop};

            if (tx_pop) begin
                trp   <= trp + 2'd1;
                tbusy <= 1'b1;
                txd_r <= 1'b0;          // start bit
                tsh   <= txmem[trp];
                tcyc  <= '0;
                tbit  <= '0;
            end else if (tbusy) begin
                if (tcyc == 6'd63) begin
                    tcyc <= '0;
                    if (tbit == 4'd9) begin
                        tbusy <= 1'b0;   // stop bit finished
                        txd_r <= 1'b1;
                    end else if (tbit == 4'd8) begin
                        txd_r <= 1'b1;   // stop bit begins
                        tbit  <= 4'd9;
                    end else begin
                        txd_r <= tsh[0]; // data bits 0..7 LSB first
                        tsh   <= {1'b0, tsh[7:1]};
                        tbit  <= tbit + 4'd1;
                    end
                end else begin
                    tcyc <= tcyc + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic       rx_in;
    logic       rbusy;
    logic [5:0] rcyc;
    logic [3:0] rbit;
    logic [7:0] rsh;
    logic [7:0] rxmem [4];
    logic [1:0] rwp, rrp;
    logic [2:0] rcount;
    logic       push;

    assign push       = rbusy && (rcyc == 6'd31) && (rbit == 4'd9) && (rcount != 3'd4);
    assign rx_data_o  = rxmem[rrp];
    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = (rcount == 3'd4);

    always_ff @(posedge clk) begin
        rx_in <= rxd_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rbusy  <= 1'b0;
            rwp    <= '0;
            rrp    <= '0;
            rcount <= '0;
            rcyc   <= '0;
            rbit   <= '0;
            rsh    <= '0;
        end else begin
            if (push) begin
                rxmem[rwp] <= rsh;
                rwp        <= rwp + 2'd1;
            end
            if (rx_rd_i) begin
                rrp <= rrp + 2'd1;
            end
            rcount <= rcount + {2'b00, push} - {2'b00, rx_rd_i};

            if (!rbusy) begin
                if (rx_in == 1'b0) begin
                    rbusy <= 1'b1;
                    rcyc  <= '0;
                    rbit  <= '0;
                end
            end else begin
                rcyc <= rcyc + 6'd1;
                if (rcyc == 6'd31) begin
                    if (rbit == 4'd0) begin
                        if (rx_in) rbusy <= 1'b0;   // false start
                    end else if (rbit <= 4'd8) begin
                        rsh <= {rx_in, rsh[7:1]};
                    end else begin
                        rbusy <= 1'b0;              // stop bit sampled, frame done
                    end
                end
                if (rcyc == 6'd63) begin
                    rbit <= rbit + 4'd1;
                end
            end
        end
    end

endmodule
