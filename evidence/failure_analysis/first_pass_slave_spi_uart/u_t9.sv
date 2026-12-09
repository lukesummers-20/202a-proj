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
    // Transmit FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwp;
    logic [1:0] txrp;
    logic [2:0] txcnt;

    // Transmitter state
    logic       busy;
    logic [5:0] ttmr;
    logic [3:0] tidx;
    logic [9:0] tframe;

    logic       tx_start;
    assign tx_start = !busy && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            txmem[txwp] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            busy    <= 1'b0;
            ttmr    <= 6'd0;
            tidx    <= 4'd0;
            tframe  <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txwp <= txwp + 2'd1;
            end

            if (tx_start) begin
                txrp   <= txrp + 2'd1;
                tframe <= {1'b1, txmem[txrp], 1'b0};
                busy   <= 1'b1;
                ttmr   <= 6'd0;
                tidx   <= 4'd0;
            end else if (busy) begin
                if (ttmr == 6'd63) begin
                    ttmr <= 6'd0;
                    if (tidx == 4'd9) begin
                        busy <= 1'b0;
                    end else begin
                        tidx <= tidx + 4'd1;
                    end
                end else begin
                    ttmr <= ttmr + 6'd1;
                end
            end

            txcnt <= txcnt + {2'b00, tx_wr_i} - {2'b00, tx_start};
        end
    end

    assign txd_o     = busy ? tframe[tidx] : 1'b1;
    assign tx_full_o = (txcnt == 3'd4);

    // ------------------------------------------------------------------
    // Receiver
    // ------------------------------------------------------------------
    logic [1:0] rxs;        // input synchronizer
    logic       rx_in;
    assign rx_in = rxs[1];

    logic       rbusy;
    logic [5:0] rcnt;
    logic [3:0] ridx;
    logic [7:0] rsh;
    logic       rx_push;

    assign rx_push = rbusy && (rcnt == 6'd31) && (ridx == 4'd9);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs <= 2'b11;
        end else begin
            rxs <= {rxs[0], rxd_i};
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rbusy <= 1'b0;
            rcnt  <= 6'd0;
            ridx  <= 4'd0;
        end else if (!rbusy) begin
            if (!rx_in) begin
                rbusy <= 1'b1;
                rcnt  <= 6'd0;
                ridx  <= 4'd0;
            end
        end else begin
            rcnt <= rcnt + 6'd1;
            if (rcnt == 6'd63 || (rcnt == 6'd31 && ridx == 4'd9)) begin
                ridx <= ridx + 4'd1;
                if (ridx == 4'd9) begin
                    rbusy <= 1'b0;
                end
            end
        end
    end

    // Shift register for data bits: sampled at mid-bit for bits 1..8
    always_ff @(posedge clk) begin
        if (rbusy && (rcnt == 6'd31) && (ridx >= 4'd1) && (ridx <= 4'd8)) begin
            rsh <= {rx_in, rsh[7:1]};
        end
    end

    // ------------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp;
    logic [1:0] rxrp;
    logic [2:0] rxcnt;

    logic       rx_store;
    assign rx_store = rx_push && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rx_store) begin
            rxmem[rxwp] <= rsh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_store) begin
                rxwp <= rxwp + 2'd1;
            end
            if (rx_rd_i) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_store} - {2'b00, rx_rd_i};
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
