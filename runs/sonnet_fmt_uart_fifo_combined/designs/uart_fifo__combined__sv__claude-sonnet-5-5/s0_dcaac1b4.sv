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

    typedef enum logic {T_IDLE = 1'b0, T_BUSY = 1'b1} tstate_t;
    typedef enum logic {R_IDLE = 1'b0, R_BUSY = 1'b1} rstate_t;

    // ---------------- TX FIFO ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;

    tstate_t    tstate;
    logic [5:0] tbc;
    logic [3:0] tbit;
    logic [7:0] tsh;
    logic       txd_q;

    logic tx_start, tx_wr;
    assign tx_start = (tstate == T_IDLE) && !cts_i && (tcnt != 3'd0);
    assign tx_wr    = tx_wr_i && (tcnt != 3'd4 || tx_start);

    assign tx_full_o = (tcnt == 3'd4);
    assign txd_o     = txd_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            twp    <= 2'd0;
            trp    <= 2'd0;
            tcnt   <= 3'd0;
            tstate <= T_IDLE;
            tbc    <= 6'd0;
            tbit   <= 4'd0;
            tsh    <= 8'd0;
            txd_q  <= 1'b1;
        end else begin
            if (tx_wr) begin
                txmem[twp] <= tx_data_i;
                twp        <= twp + 2'd1;
            end
            if (tx_start) trp <= trp + 2'd1;

            if (tx_wr && !tx_start)      tcnt <= tcnt + 3'd1;
            else if (!tx_wr && tx_start) tcnt <= tcnt - 3'd1;

            case (tstate)
                T_IDLE: begin
                    txd_q <= 1'b1;
                    if (tx_start) begin
                        tstate <= T_BUSY;
                        tbc    <= 6'd0;
                        tbit   <= 4'd0;
                        txd_q  <= 1'b0;
                        tsh    <= txmem[trp];
                    end
                end
                T_BUSY: begin
                    tbc <= tbc + 6'd1;
                    if (tbc == 6'd63) begin
                        if (tbit == 4'd9) begin
                            tstate <= T_IDLE;
                            txd_q  <= 1'b1;
                        end else begin
                            tbit <= tbit + 4'd1;
                            if (tbit < 4'd8) begin
                                txd_q <= tsh[0];
                                tsh   <= {1'b0, tsh[7:1]};
                            end else begin
                                txd_q <= 1'b1;
                            end
                        end
                    end
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;

    logic       rx_s1, rx_s2;
    rstate_t    rstate;
    logic [5:0] rbc;
    logic [3:0] rbit;
    logic [7:0] rsh;

    logic rx_push, rx_pop;
    assign rx_pop = rx_rd_i && (rcnt != 3'd0);

    assign rx_push = (rstate == R_BUSY) && (rbc == 6'd31) && (rbit == 4'd9) && (rcnt != 3'd4);

    assign rx_data_o  = rxmem[rrp];
    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1  <= 1'b1;
            rx_s2  <= 1'b1;
            rstate <= R_IDLE;
            rbc    <= 6'd0;
            rbit   <= 4'd0;
            rsh    <= 8'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcnt   <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            case (rstate)
                R_IDLE: begin
                    if (!rx_s2) begin
                        rstate <= R_BUSY;
                        rbc    <= 6'd0;
                        rbit   <= 4'd0;
                    end
                end
                R_BUSY: begin
                    rbc <= rbc + 6'd1;
                    if (rbc == 6'd31) begin
                        rbit <= rbit + 4'd1;
                        if (rbit == 4'd0) begin
                            if (rx_s2) rstate <= R_IDLE; // false start
                        end else if (rbit == 4'd9) begin
                            rstate <= R_IDLE;
                        end else begin
                            rsh <= {rx_s2, rsh[7:1]};
                        end
                    end
                end
                default: rstate <= R_IDLE;
            endcase

            if (rx_push) begin
                rxmem[rwp] <= rsh;
                rwp        <= rwp + 2'd1;
            end
            if (rx_pop) rrp <= rrp + 2'd1;

            if (rx_push && !rx_pop)      rcnt <= rcnt + 3'd1;
            else if (!rx_push && rx_pop) rcnt <= rcnt - 3'd1;
        end
    end

endmodule
