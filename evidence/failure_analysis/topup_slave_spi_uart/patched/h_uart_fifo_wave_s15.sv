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

    typedef enum logic [0:0] {T_IDLE, T_BUSY} tx_st_t;
    typedef enum logic [0:0] {R_IDLE, R_BUSY} rx_st_t;

    // ---------------- Transmit ----------------
    tx_st_t       tx_st;
    logic [7:0]   txmem [0:3];
    logic [1:0]   twp, trp;
    logic [2:0]   tcnt;
    logic [5:0]   tclk;
    logic [3:0]   tbit;
    logic [7:0]   tsh;
    logic         tx_push, tx_pop;

    assign tx_full_o = (tcnt == 3'd4);
    assign tx_push   = tx_wr_i && (tcnt != 3'd4);
    assign tx_pop    = (tx_st == T_IDLE) && (tcnt != 3'd0) && !cts_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= '0;
            trp   <= '0;
            tcnt  <= '0;
            tx_st <= T_IDLE;
            txd_o <= 1'b1;
            tclk  <= '0;
            tbit  <= '0;
            tsh   <= '0;
        end else begin
            if (tx_push) begin
                txmem[twp] <= tx_data_i;
                twp <= twp + 2'd1;
            end
            if (tx_push && !tx_pop)
                tcnt <= tcnt + 3'd1;
            else if (tx_pop && !tx_push)
                tcnt <= tcnt - 3'd1;

            case (tx_st)
                T_IDLE: begin
                    if (tx_pop) begin
                        tx_st <= T_BUSY;
                        tsh   <= txmem[trp];
                        trp   <= trp + 2'd1;
                        tclk  <= '0;
                        tbit  <= '0;
                        txd_o <= 1'b0;
                    end
                end
                T_BUSY: begin
                    if (tclk == 6'd63) begin
                        tclk <= '0;
                        if (tbit == 4'd9) begin
                            tx_st <= T_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tbit  <= tbit + 4'd1;
                            txd_o <= (tbit < 4'd8) ? tsh[tbit[2:0]] : 1'b1;
                        end
                    end else begin
                        tclk <= tclk + 6'd1;
                    end
                end
                default: tx_st <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receive ----------------
    rx_st_t       rx_st;
    logic [7:0]   rxmem [0:3];
    logic [1:0]   rwp, rrp;
    logic [2:0]   rcnt;
    logic [5:0]   rclk;
    logic [3:0]   rbit;
    logic [7:0]   rsh;
    logic         rx_push, rx_pop;

    assign rx_push    = (rx_st == R_BUSY) && (rclk == 6'd31) && (rbit == 4'd9) && (rcnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rcnt != 3'd0);
    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);
    assign rx_data_o  = rxmem[rrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp   <= '0;
            rrp   <= '0;
            rcnt  <= '0;
            rx_st <= R_IDLE;
            rclk  <= '0;
            rbit  <= '0;
            rsh   <= '0;
        end else begin
            if (rx_push) begin
                rxmem[rwp] <= rsh;
                rwp <= rwp + 2'd1;
            end
            if (rx_pop)
                rrp <= rrp + 2'd1;
            if (rx_push && !rx_pop)
                rcnt <= rcnt + 3'd1;
            else if (rx_pop && !rx_push)
                rcnt <= rcnt - 3'd1;

            case (rx_st)
                R_IDLE: begin
                    if (!rxd_i) begin
                        rx_st <= R_BUSY;
                        rclk  <= '0;
                        rbit  <= '0;
                    end
                end
                R_BUSY: begin
                    if (rclk == 6'd63) begin
                        rclk <= '0;
                        if (rbit == 4'd9) begin
                            rx_st <= R_IDLE;
                        end else begin
                            rbit <= rbit + 4'd1;
                        end
                    end else begin
                        rclk <= rclk + 6'd1;
                        if (rclk == 6'd31) begin if (rbit == 4'd9) rx_st <= R_IDLE;
                            if (rbit == 4'd0) begin
                                if (rxd_i)
                                    rx_st <= R_IDLE; // false start
                            end else if (rbit <= 4'd8) begin
                                rsh[rbit[2:0] - 3'd1] <= rxd_i;
                            end
                        end
                    end
                end
                default: rx_st <= R_IDLE;
            endcase
        end
    end

endmodule
