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
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    // Transmitter state
    logic        txbusy;
    logic [5:0]  txcyc;     // clk cycles within current bit (0..63)
    logic [3:0]  txbit;     // bit index within frame (0..9)
    logic [9:0]  txsh;      // {stop, data[7:0], start}; txsh[0] is current bit

    logic tx_start;
    assign tx_start = !txbusy && !cts_i && (txcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp   <= 2'd0;
            txrp   <= 2'd0;
            txcnt  <= 3'd0;
            txbusy <= 1'b0;
            txcyc  <= 6'd0;
            txbit  <= 4'd0;
            txsh   <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end

            txcnt <= txcnt + {2'd0, (tx_wr_i & (txcnt != 3'd4))}
                           - {2'd0, tx_start};

            if (tx_start) begin
                txsh   <= {1'b1, txmem[txrp], 1'b0};
                txrp   <= txrp + 2'd1;
                txbusy <= 1'b1;
                txcyc  <= 6'd0;
                txbit  <= 4'd0;
            end else if (txbusy) begin
                if (txcyc == 6'd63) begin
                    txcyc <= 6'd0;
                    txsh  <= {1'b1, txsh[9:1]};
                    txbit <= txbit + 4'd1;
                    if (txbit == 4'd9)
                        txbusy <= 1'b0;
                end else begin
                    txcyc <= txcyc + 6'd1;
                end
            end
        end
    end

    assign txd_o      = txbusy ? txsh[0] : 1'b1;
    assign tx_full_o  = (txcnt == 3'd4);

    // ------------------------------------------------------------------
    // Receiver
    // ------------------------------------------------------------------
    logic rx_s1, rx_s2;      // synchronizer for rxd_i

    logic       rxbusy;
    logic [5:0] rcnt;        // clk cycles since start-bit detection (wraps per bit)
    logic [3:0] rbit;        // bit index (0 = start, 1..8 data, 9 = stop)
    logic [7:0] rsh;         // received data shift register

    logic rx_store;
    assign rx_store = rxbusy && (rcnt == 6'd31) && (rbit == 4'd9) && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1  <= 1'b1;
            rx_s2  <= 1'b1;
            rxbusy <= 1'b0;
            rcnt   <= 6'd0;
            rbit   <= 4'd0;
            rsh    <= 8'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (!rxbusy) begin
                if (!rx_s2) begin
                    rxbusy <= 1'b1;
                    rcnt   <= 6'd0;
                    rbit   <= 4'd0;
                end
            end else begin
                rcnt <= rcnt + 6'd1;
                if (rcnt == 6'd63)
                    rbit <= rbit + 4'd1;

                if (rcnt == 6'd31) begin
                    if (rbit == 4'd0) begin
                        // start bit centre: abort if not a valid start
                        if (rx_s2)
                            rxbusy <= 1'b0;
                    end else if (rbit <= 4'd8) begin
                        rsh <= {rx_s2, rsh[7:1]};
                    end else begin
                        // stop bit centre: frame complete
                        rxbusy <= 1'b0;
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;

    logic rx_pop;
    assign rx_pop = rx_rd_i && (rxcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_store) begin
                rxmem[rxwp] <= rsh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop)
                rxrp <= rxrp + 2'd1;

            rxcnt <= rxcnt + {2'd0, rx_store} - {2'd0, rx_pop};
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
