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

    logic       tx_start;
    logic       tx_push;

    always_comb begin
        tx_push  = tx_wr_i && (txcnt != 3'd4);
        tx_start = !busy_q && !cts_i && (txcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp  <= 2'd0;
            txrp  <= 2'd0;
            txcnt <= 3'd0;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (tx_start)
                txrp <= txrp + 2'd1;
            case ({tx_push, tx_start})
                2'b10:   txcnt <= txcnt + 3'd1;
                2'b01:   txcnt <= txcnt - 3'd1;
                default: txcnt <= txcnt;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Transmitter (10-bit frame shift register, 64 clk per bit)
    // ------------------------------------------------------------------
    logic       busy_q;
    logic [9:0] txsr;
    logic [5:0] txcyc;
    logic [3:0] txbit;

    always_ff @(posedge clk) begin
        if (rst) begin
            busy_q <= 1'b0;
            txsr   <= 10'h3FF;
            txcyc  <= 6'd0;
            txbit  <= 4'd0;
        end else if (!busy_q) begin
            if (tx_start) begin
                busy_q <= 1'b1;
                txsr   <= {1'b1, txmem[txrp], 1'b0};
                txcyc  <= 6'd0;
                txbit  <= 4'd0;
            end
        end else begin
            txcyc <= txcyc + 6'd1;
            if (txcyc == 6'd63) begin
                txbit <= txbit + 4'd1;
                txsr  <= {1'b1, txsr[9:1]};
                if (txbit == 4'd9)
                    busy_q <= 1'b0;
            end
        end
    end

    always_comb begin
        txd_o     = busy_q ? txsr[0] : 1'b1;
        tx_full_o = (txcnt == 3'd4);
    end

    // ------------------------------------------------------------------
    // Receiver input synchronizer
    // ------------------------------------------------------------------
    logic [1:0] rxsync;
    logic       rxs;

    always_ff @(posedge clk) begin
        if (rst)
            rxsync <= 2'b11;
        else
            rxsync <= {rxsync[0], rxd_i};
    end

    assign rxs = rxsync[1];

    // ------------------------------------------------------------------
    // Receiver frame logic (sample at ~mid-bit)
    // ------------------------------------------------------------------
    logic       rbusy;
    logic [5:0] rc;
    logic [3:0] rb;
    logic [7:0] rsr;
    logic       rx_push;

    always_comb begin
        rx_push = rbusy && (rc == 6'd31) && (rb == 4'd9) && rxs && (rxcnt != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rbusy <= 1'b0;
            rc    <= 6'd0;
            rb    <= 4'd0;
            rsr   <= 8'd0;
        end else if (!rbusy) begin
            if (!rxs) begin
                rbusy <= 1'b1;
                rc    <= 6'd0;
                rb    <= 4'd0;
            end
        end else begin
            rc <= rc + 6'd1;
            if (rc == 6'd31) begin
                if (rb == 4'd0) begin
                    if (rxs)
                        rbusy <= 1'b0;   // false start
                    else
                        rb <= 4'd1;
                end else if (rb <= 4'd8) begin
                    rsr <= {rxs, rsr[7:1]};
                    rb  <= rb + 4'd1;
                end else begin
                    rbusy <= 1'b0;       // stop bit sampled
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
    logic       rx_pop;

    always_comb begin
        rx_pop = rx_rd_i && (rxcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_push) begin
                rxmem[rxwp] <= rsr;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop)
                rxrp <= rxrp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rxcnt <= rxcnt + 3'd1;
                2'b01:   rxcnt <= rxcnt - 3'd1;
                default: rxcnt <= rxcnt;
            endcase
        end
    end

    always_comb begin
        rx_data_o  = rxmem[rxrp];
        rx_empty_o = (rxcnt == 3'd0);
        rts_o      = (rxcnt == 3'd4);
    end

endmodule
