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

    typedef enum logic {T_IDLE = 1'b0, T_SEND = 1'b1} tx_state_t;
    typedef enum logic {R_IDLE = 1'b0, R_RECV = 1'b1} rx_state_t;

    // ---------------- TX FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_pop;

    tx_state_t  tstate;
    logic [5:0] tcnt;
    logic [3:0] tidx;
    logic [7:0] tsh;
    logic       txd_r;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;
    assign tx_pop    = (tstate == T_IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tstate <= T_IDLE;
            tcnt   <= 6'd0;
            tidx   <= 4'd0;
            tsh    <= 8'hFF;
            txd_r  <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_i, tx_pop})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            case (tstate)
                T_IDLE: begin
                    txd_r <= 1'b1;
                    if (tx_pop) begin
                        tsh    <= tx_mem[tx_rp];
                        txd_r  <= 1'b0;
                        tstate <= T_SEND;
                        tcnt   <= 6'd0;
                        tidx   <= 4'd0;
                    end
                end
                T_SEND: begin
                    tcnt <= tcnt + 6'd1;
                    if (tcnt == 6'd63) begin
                        if (tidx == 4'd9) begin
                            tstate <= T_IDLE;
                            txd_r  <= 1'b1;
                        end else begin
                            tidx  <= tidx + 4'd1;
                            txd_r <= tsh[0];
                            tsh   <= {1'b1, tsh[7:1]};
                        end
                    end
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // ---------------- RX ----------------
    logic       rx_m, rx_s;
    rx_state_t  rstate;
    logic [5:0] rcnt;
    logic [3:0] ridx;
    logic [7:0] rsh;
    logic       rx_push;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_pop;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    logic [5:0] rthresh;
    assign rthresh = (ridx == 4'd0) ? 6'd31 : 6'd63;
    assign rx_push = (rstate == R_RECV) && (rcnt == rthresh) && (ridx == 4'd9)
                     && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_m   <= 1'b1;
            rx_s   <= 1'b1;
            rstate <= R_IDLE;
            rcnt   <= 6'd0;
            ridx   <= 4'd0;
            rsh    <= 8'd0;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
        end else begin
            rx_m <= rxd_i;
            rx_s <= rx_m;

            case (rstate)
                R_IDLE: begin
                    if (!rx_s) begin
                        rstate <= R_RECV;
                        rcnt   <= 6'd0;
                        ridx   <= 4'd0;
                    end
                end
                R_RECV: begin
                    if (rcnt == rthresh) begin
                        rcnt <= 6'd0;
                        if (ridx == 4'd9) begin
                            rstate <= R_IDLE;
                        end else begin
                            ridx <= ridx + 4'd1;
                            if (ridx != 4'd0)
                                rsh <= {rx_s, rsh[7:1]};
                        end
                    end else begin
                        rcnt <= rcnt + 6'd1;
                    end
                end
                default: rstate <= R_IDLE;
            endcase

            if (rx_push) begin
                rx_mem[rx_wp] <= rsh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
