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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    tx_state_t tx_st;
    rx_state_t rx_st;

    // Transmit FIFO
    logic [7:0] txmem [0:3];
    logic [1:0] txwr, txrd;
    logic [2:0] txcnt;
    logic [7:0] tx_head;
    logic       tx_start;

    // Transmit frame engine
    logic [5:0] tcnt;
    logic [3:0] bidx;
    logic [7:0] tsh;

    // Receive synchronizer
    logic rxd_s1, rxd_s2;

    // Receive frame engine
    logic [5:0] rcnt;
    logic [3:0] ridx;
    logic [7:0] rsh;
    logic       rx_push;

    // Receive FIFO
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwr, rxrd;
    logic [2:0] rxcnt;
    logic       rx_pop;

    // ---------------- Transmit side ----------------
    always_comb begin
        tx_head  = txmem[txrd];
        tx_start = (tx_st == T_IDLE) && (!cts_i) && (txcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st  <= T_IDLE;
            tcnt   <= 6'd0;
            bidx   <= 4'd0;
            tsh    <= 8'd0;
            txwr   <= 2'd0;
            txrd   <= 2'd0;
            txcnt  <= 3'd0;
        end else begin
            if (tx_st == T_IDLE) begin
                if (tx_start) begin
                    tx_st <= T_BUSY;
                    tsh   <= tx_head;
                    bidx  <= 4'd0;
                    tcnt  <= 6'd0;
                    txrd  <= txrd + 2'd1;
                end
            end else begin
                if (tcnt == 6'd63) begin
                    tcnt <= 6'd0;
                    if (bidx == 4'd9)
                        tx_st <= T_IDLE;
                    else
                        bidx <= bidx + 4'd1;
                end else begin
                    tcnt <= tcnt + 6'd1;
                end
            end

            if (tx_wr_i) begin
                txmem[txwr] <= tx_data_i;
                txwr        <= txwr + 2'd1;
            end

            case ({tx_wr_i, tx_start})
                2'b10:   txcnt <= txcnt + 3'd1;
                2'b01:   txcnt <= txcnt - 3'd1;
                default: txcnt <= txcnt;
            endcase
        end
    end

    always_comb begin
        if (tx_st == T_IDLE)
            txd_o = 1'b1;
        else if (bidx == 4'd0)
            txd_o = 1'b0;
        else if (bidx == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tsh[bidx - 4'd1];
        tx_full_o = (txcnt == 3'd4);
    end

    // ---------------- Receive side ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s2 <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;
        end
    end

    always_comb begin
        rx_push = (rx_st == R_BUSY) && (rcnt == 6'd31) && (ridx == 4'd9) && (rxcnt != 3'd4);
        rx_pop  = rx_rd_i && (rxcnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st  <= R_IDLE;
            rcnt   <= 6'd0;
            ridx   <= 4'd0;
            rsh    <= 8'd0;
            rxwr   <= 2'd0;
            rxrd   <= 2'd0;
            rxcnt  <= 3'd0;
        end else begin
            if (rx_st == R_IDLE) begin
                if (!rxd_s2) begin
                    rx_st <= R_BUSY;
                    rcnt  <= 6'd0;
                    ridx  <= 4'd0;
                end
            end else begin
                rcnt <= (rcnt == 6'd63) ? 6'd0 : rcnt + 6'd1;

                if (rcnt == 6'd31) begin
                    if (ridx == 4'd0) begin
                        if (rxd_s2)
                            rx_st <= R_IDLE; // false start
                    end else if (ridx <= 4'd8) begin
                        rsh[ridx - 4'd1] <= rxd_s2;
                    end
                end

                if (rcnt == 6'd31 && ridx == 4'd9) rx_st <= R_IDLE; if (rcnt == 6'd63) begin
                    if (ridx == 4'd9)
                        rx_st <= R_IDLE;
                    else
                        ridx <= ridx + 4'd1;
                end
            end

            if (rx_push) begin
                rxmem[rxwr] <= rsh;
                rxwr        <= rxwr + 2'd1;
            end

            if (rx_pop)
                rxrd <= rxrd + 2'd1;

            case ({rx_push, rx_pop})
                2'b10:   rxcnt <= rxcnt + 3'd1;
                2'b01:   rxcnt <= rxcnt - 3'd1;
                default: rxcnt <= rxcnt;
            endcase
        end
    end

    always_comb begin
        rx_data_o  = rxmem[rxrd];
        rx_empty_o = (rxcnt == 3'd0);
        rts_o      = (rxcnt == 3'd4);
    end

endmodule
