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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwr;
    logic [1:0] txrd;
    logic [2:0] txcnt;
    state_t     txs;
    logic [5:0] txtick;
    logic [3:0] txbit;
    logic [7:0] txsh;
    logic       txpush;
    logic       txstart;

    assign tx_full_o = (txcnt == 3'd4);
    assign txpush    = tx_wr_i && !tx_full_o;
    assign txstart   = (txs == S_IDLE) && !cts_i && (txcnt != 3'd0);

    // Line output: idle high, start 0, data LSB first (txsh[0]), stop 1
    always_comb begin
        if (txs == S_IDLE)
            txd_o = 1'b1;
        else if (txbit == 4'd0)
            txd_o = 1'b0;
        else if (txbit == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = txsh[0];
    end

    always_ff @(posedge clk) begin
        if (txpush)
            txmem[txwr] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwr    <= 2'd0;
            txrd    <= 2'd0;
            txcnt   <= 3'd0;
            txs     <= S_IDLE;
            txtick  <= 6'd0;
            txbit   <= 4'd0;
            txsh    <= 8'd0;
        end else begin
            if (txpush)
                txwr <= txwr + 2'd1;

            case ({txpush, txstart})
                2'b10:   txcnt <= txcnt + 3'd1;
                2'b01:   txcnt <= txcnt - 3'd1;
                default: txcnt <= txcnt;
            endcase

            if (txstart) begin
                txs    <= S_BUSY;
                txsh   <= txmem[txrd];
                txrd   <= txrd + 2'd1;
                txbit  <= 4'd0;
                txtick <= 6'd0;
            end else if (txs == S_BUSY) begin
                if (txtick == 6'd63) begin
                    txtick <= 6'd0;
                    if (txbit == 4'd9) begin
                        txs <= S_IDLE;
                    end else begin
                        txbit <= txbit + 4'd1;
                        if (txbit >= 4'd1 && txbit <= 4'd8)
                            txsh <= {1'b0, txsh[7:1]};
                    end
                end else begin
                    txtick <= txtick + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwr;
    logic [1:0] rxrd;
    logic [2:0] rxcnt;
    state_t     rxs;
    logic [5:0] rxtick;
    logic [3:0] rxbit;
    logic [7:0] rxsh;
    logic       rxpush;
    logic       rxpop;

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrd];
    assign rxpop      = rx_rd_i && (rxcnt != 3'd0);
    assign rxpush     = (rxs == S_BUSY) && (rxtick == 6'd31) && (rxbit == 4'd9) && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rxpush)
            rxmem[rxwr] <= rxsh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwr   <= 2'd0;
            rxrd   <= 2'd0;
            rxcnt  <= 3'd0;
            rxs    <= S_IDLE;
            rxtick <= 6'd0;
            rxbit  <= 4'd0;
            rxsh   <= 8'd0;
        end else begin
            if (rxpush)
                rxwr <= rxwr + 2'd1;
            if (rxpop)
                rxrd <= rxrd + 2'd1;

            case ({rxpush, rxpop})
                2'b10:   rxcnt <= rxcnt + 3'd1;
                2'b01:   rxcnt <= rxcnt - 3'd1;
                default: rxcnt <= rxcnt;
            endcase

            if (rxs == S_IDLE) begin
                if (!rxd_i) begin
                    rxs    <= S_BUSY;
                    rxtick <= 6'd1;
                    rxbit  <= 4'd0;
                end
            end else begin
                if (rxtick == 6'd63) begin
                    rxtick <= 6'd0;
                    rxbit  <= rxbit + 4'd1;
                end else begin
                    rxtick <= rxtick + 6'd1;
                end

                if (rxtick == 6'd31) begin
                    if (rxbit == 4'd0) begin
                        // false start bit: abandon frame
                        if (rxd_i)
                            rxs <= S_IDLE;
                    end else if (rxbit <= 4'd8) begin
                        rxsh <= {rxd_i, rxsh[7:1]};
                    end else begin
                        // stop bit sampled: frame complete (push handled via rxpush)
                        rxs <= S_IDLE;
                    end
                end
            end
        end
    end

endmodule
