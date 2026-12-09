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
    // Transmit path
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {T_IDLE, T_BUSY} tx_st_t;

    tx_st_t     tst;
    logic [3:0] tbit;
    logic [5:0] tcnt;
    logic [7:0] tsh;
    logic [7:0] txmem [0:3];
    logic [1:0] twr_p;
    logic [1:0] trd_p;
    logic [2:0] tcount;
    logic       start_tx;
    logic       wr_ok;
    logic       pop;

    always_comb begin
        start_tx = (tst == T_IDLE) && (tcount != 3'd0) && !cts_i;
        wr_ok    = tx_wr_i && (tcount != 3'd4);
        pop      = start_tx;
        tx_full_o = (tcount == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tst    <= T_IDLE;
            tbit   <= 4'd0;
            tcnt   <= 6'd0;
            tsh    <= 8'd0;
            twr_p  <= 2'd0;
            trd_p  <= 2'd0;
            tcount <= 3'd0;
            txd_o  <= 1'b1;
        end else begin
            if (wr_ok) begin
                txmem[twr_p] <= tx_data_i;
                twr_p        <= twr_p + 2'd1;
            end
            if (pop) begin
                trd_p <= trd_p + 2'd1;
            end
            tcount <= tcount + {2'b0, wr_ok} - {2'b0, pop};

            case (tst)
                T_IDLE: begin
                    if (start_tx) begin
                        tst   <= T_BUSY;
                        tcnt  <= 6'd0;
                        tbit  <= 4'd0;
                        txd_o <= 1'b0;
                        tsh   <= txmem[trd_p];
                    end
                end
                T_BUSY: begin
                    if (tcnt == 6'd63) begin
                        tcnt <= 6'd0;
                        if (tbit == 4'd9) begin
                            tst   <= T_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tbit  <= tbit + 4'd1;
                            txd_o <= tsh[0];
                            tsh   <= {1'b1, tsh[7:1]};
                        end
                    end else begin
                        tcnt <= tcnt + 6'd1;
                    end
                end
                default: tst <= T_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Receive path
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {R_IDLE, R_RUN} rx_st_t;

    logic       rxs1, rxs2;
    rx_st_t     rst_st;
    logic [3:0] rbit;
    logic [5:0] rcnt;
    logic [7:0] rsh;
    logic       push;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs2 <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rst_st <= R_IDLE;
            rbit   <= 4'd0;
            rcnt   <= 6'd0;
            rsh    <= 8'd0;
            push   <= 1'b0;
        end else begin
            push <= 1'b0;
            case (rst_st)
                R_IDLE: begin
                    if (!rxs2) begin
                        rst_st <= R_RUN;
                        rbit   <= 4'd0;
                        rcnt   <= 6'd0;
                    end
                end
                R_RUN: begin
                    if (rcnt == 6'd63) begin
                        rcnt <= 6'd0;
                        if (rbit == 4'd9) begin
                            rst_st <= R_IDLE;
                        end else begin
                            rbit <= rbit + 4'd1;
                        end
                    end else begin
                        rcnt <= rcnt + 6'd1;
                    end

                    if (rcnt == 6'd31) begin
                        if (rbit == 4'd0) begin
                            if (rxs2) rst_st <= R_IDLE; // false start
                        end else if (rbit <= 4'd8) begin
                            rsh <= {rxs2, rsh[7:1]};
                        end else if (rbit == 4'd9) begin
                            push <= 1'b1; rst_st <= R_IDLE;
                        end
                    end
                end
                default: rst_st <= R_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] rmem [0:3];
    logic [1:0] rwp;
    logic [1:0] rrp;
    logic [2:0] rcount;
    logic       rpush_ok;
    logic       rpop_ok;

    always_comb begin
        rpush_ok   = push && (rcount != 3'd4);
        rpop_ok    = rx_rd_i && (rcount != 3'd0);
        rx_empty_o = (rcount == 3'd0);
        rts_o      = (rcount == 3'd4);
        rx_data_o  = rmem[rrp];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcount <= 3'd0;
        end else begin
            if (rpush_ok) begin
                rmem[rwp] <= rsh;
                rwp       <= rwp + 2'd1;
            end
            if (rpop_ok) begin
                rrp <= rrp + 2'd1;
            end
            rcount <= rcount + {2'b0, rpush_ok} - {2'b0, rpop_ok};
        end
    end

endmodule
