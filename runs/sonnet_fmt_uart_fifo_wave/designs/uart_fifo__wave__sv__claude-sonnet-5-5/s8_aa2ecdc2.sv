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

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wptr, tx_rptr;
    logic [2:0] tx_cnt;

    typedef enum logic {T_IDLE, T_BUSY} tstate_t;
    tstate_t    tstate;
    logic [5:0] tcnt;
    logic [3:0] tbit;
    logic [9:0] tsh;

    logic tx_start, tx_we;
    assign tx_start  = (tstate == T_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_we     = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (tx_we) txmem[tx_wptr] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr <= 2'd0;
            tx_rptr <= 2'd0;
            tx_cnt  <= 3'd0;
            tstate  <= T_IDLE;
            tcnt    <= 6'd0;
            tbit    <= 4'd0;
            tsh     <= 10'h3FF;
            txd_o   <= 1'b1;
        end else begin
            if (tx_we) tx_wptr <= tx_wptr + 2'd1;
            if (tx_start) tx_rptr <= tx_rptr + 2'd1;
            tx_cnt <= tx_cnt + {2'b0, tx_we} - {2'b0, tx_start};

            case (tstate)
                T_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_start) begin
                        tstate <= T_BUSY;
                        tsh    <= {1'b1, txmem[tx_rptr], 1'b0};
                        txd_o  <= 1'b0;
                        tcnt   <= 6'd0;
                        tbit   <= 4'd0;
                    end
                end
                T_BUSY: begin
                    tcnt <= tcnt + 6'd1;
                    if (tcnt == 6'd63) begin
                        if (tbit == 4'd9) begin
                            tstate <= T_IDLE;
                            txd_o  <= 1'b1;
                        end else begin
                            tbit  <= tbit + 4'd1;
                            tsh   <= {1'b1, tsh[9:1]};
                            txd_o <= tsh[1];
                        end
                    end
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receiver ----------------
    logic rx1, rx2;

    typedef enum logic {R_IDLE, R_RUN} rstate_t;
    rstate_t    rstate;
    logic [5:0] rcnt;
    logic [3:0] rbit;
    logic [7:0] rsh;
    logic [7:0] rhold;
    logic       pend;
    logic [5:0] pcnt;

    logic       rx_push;
    assign rx_push = pend && (pcnt == 6'd43);

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wptr, rx_rptr;
    logic [2:0] rx_cnt;

    logic rx_we, rx_re;
    assign rx_we      = rx_push && (rx_cnt != 3'd4);
    assign rx_re      = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rptr];

    always_ff @(posedge clk) begin
        if (rx_we) rxmem[rx_wptr] <= rhold;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wptr <= 2'd0;
            rx_rptr <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            if (rx_we) rx_wptr <= rx_wptr + 2'd1;
            if (rx_re) rx_rptr <= rx_rptr + 2'd1;
            rx_cnt <= rx_cnt + {2'b0, rx_we} - {2'b0, rx_re};
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx1    <= 1'b1;
            rx2    <= 1'b1;
            rstate <= R_IDLE;
            rcnt   <= 6'd0;
            rbit   <= 4'd0;
            rsh    <= 8'd0;
            rhold  <= 8'd0;
            pend   <= 1'b0;
            pcnt   <= 6'd0;
        end else begin
            rx1 <= rxd_i;
            rx2 <= rx1;

            if (pend) begin
                pcnt <= pcnt + 6'd1;
                if (pcnt == 6'd43) pend <= 1'b0;
            end

            case (rstate)
                R_IDLE: begin
                    if (rx2 && !rx1) begin
                        rstate <= R_RUN;
                        rcnt   <= 6'd32;
                        rbit   <= 4'd0;
                    end
                end
                R_RUN: begin
                    rcnt <= rcnt + 6'd1;
                    if (rcnt == 6'd63) begin
                        if (rbit == 4'd0) begin
                            if (rx1) rstate <= R_IDLE; // false start
                            else     rbit   <= 4'd1;
                        end else if (rbit <= 4'd8) begin
                            rsh  <= {rx1, rsh[7:1]};
                            rbit <= rbit + 4'd1;
                        end else begin
                            rstate <= R_IDLE;
                            if (rx1) begin
                                rhold <= rsh;
                                pend  <= 1'b1;
                                pcnt  <= 6'd0;
                            end
                        end
                    end
                end
                default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule
