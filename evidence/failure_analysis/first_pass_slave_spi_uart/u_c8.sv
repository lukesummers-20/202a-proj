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

    typedef enum logic {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_st_t;
    typedef enum logic {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_st_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    tx_st_t     tx_st;
    logic [3:0] tbit;
    logic [5:0] tcnt;
    logic [7:0] tsh;

    logic can_start;
    logic tx_frame_end;
    logic tx_pop;

    always_comb begin
        can_start    = (!cts_i) && (txcnt != 3'd0);
        tx_frame_end = (tx_st == T_BUSY) && (tcnt == 6'd63) && (tbit == 4'd9);
        tx_pop       = ((tx_st == T_IDLE) || tx_frame_end) && can_start;
        tx_full_o    = (txcnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            txmem[txwp] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp   <= 2'd0;
            txrp   <= 2'd0;
            txcnt  <= 3'd0;
            tx_st  <= T_IDLE;
            txd_o  <= 1'b1;
            tbit   <= 4'd0;
            tcnt   <= 6'd0;
            tsh    <= 8'd0;
        end else begin
            if (tx_wr_i) txwp <= txwp + 2'd1;
            if (tx_pop)  txrp <= txrp + 2'd1;
            txcnt <= txcnt + {2'b00, tx_wr_i} - {2'b00, tx_pop};

            case (tx_st)
                T_IDLE: begin
                    if (can_start) begin
                        tx_st <= T_BUSY;
                        txd_o <= 1'b0;
                        tbit  <= 4'd0;
                        tcnt  <= 6'd0;
                        tsh   <= txmem[txrp];
                    end else begin
                        txd_o <= 1'b1;
                    end
                end
                T_BUSY: begin
                    if (tcnt != 6'd63) begin
                        tcnt <= tcnt + 6'd1;
                    end else begin
                        tcnt <= 6'd0;
                        if (tbit == 4'd9) begin
                            if (can_start) begin
                                tbit <= 4'd0;
                                txd_o <= 1'b0;
                                tsh  <= txmem[txrp];
                            end else begin
                                tx_st <= T_IDLE;
                                txd_o <= 1'b1;
                            end
                        end else begin
                            tbit <= tbit + 4'd1;
                            if (tbit == 4'd8) begin
                                txd_o <= 1'b1;
                            end else begin
                                txd_o <= tsh[0];
                                tsh   <= tsh >> 1;
                            end
                        end
                    end
                end
                default: begin
                    tx_st <= T_IDLE;
                    txd_o <= 1'b1;
                end
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic rxs1, rxs2;
    logic [7:0] rxmem [4];
    logic [1:0] rwp, rrp;
    logic [2:0] rcount;
    rx_st_t     rx_st;
    logic [3:0] rbit;
    logic [5:0] rcnt;
    logic [7:0] rsh;
    logic       rx_push;

    always_comb begin
        rx_push    = (rx_st == R_BUSY) && (rbit == 4'd9) && (rcnt == 6'd31) && (rcount < 3'd4);
        rx_empty_o = (rcount == 3'd0);
        rts_o      = (rcount == 3'd4);
        rx_data_o  = rxmem[rrp];
    end

    always_ff @(posedge clk) begin
        if (rx_push) begin
            rxmem[rwp] <= rsh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1   <= 1'b1;
            rxs2   <= 1'b1;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcount <= 3'd0;
            rx_st  <= R_IDLE;
            rbit   <= 4'd0;
            rcnt   <= 6'd0;
            rsh    <= 8'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;

            if (rx_push)   rwp <= rwp + 2'd1;
            if (rx_rd_i)   rrp <= rrp + 2'd1;
            rcount <= rcount + {2'b00, rx_push} - {2'b00, rx_rd_i};

            case (rx_st)
                R_IDLE: begin
                    if (!rxs2) begin
                        rx_st <= R_BUSY;
                        rbit  <= 4'd0;
                        rcnt  <= 6'd0;
                    end
                end
                R_BUSY: begin
                    if (rcnt == 6'd31 && rbit >= 4'd1 && rbit <= 4'd8) begin
                        rsh <= {rxs2, rsh[7:1]};
                    end
                    if (rcnt != 6'd63 && !(rcnt == 6'd31 && rbit == 4'd9)) begin
                        rcnt <= rcnt + 6'd1;
                    end else begin
                        rcnt <= 6'd0;
                        if (rbit == 4'd9) begin
                            rx_st <= R_IDLE;
                        end else begin
                            rbit <= rbit + 4'd1;
                        end
                    end
                end
                default: rx_st <= R_IDLE;
            endcase
        end
    end

endmodule
