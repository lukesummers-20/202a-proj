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

    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_ACTIVE = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] twp, trp;
    logic [2:0] tcnt;
    logic       tbusy;
    logic [3:0] tbit;
    logic [5:0] tcyc;
    logic [7:0] tsh;
    logic       tx_pop;

    assign tx_pop     = !tbusy && !cts_i && (tcnt != 3'd0);
    assign tx_full_o  = (tcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            twp   <= 2'd0;
            trp   <= 2'd0;
            tcnt  <= 3'd0;
            tbusy <= 1'b0;
            tbit  <= 4'd0;
            tcyc  <= 6'd0;
            tsh   <= 8'd0;
            txd_o <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txmem[twp] <= tx_data_i;
                twp        <= twp + 2'd1;
            end
            if (tx_pop) trp <= trp + 2'd1;
            tcnt <= tcnt + {2'b00, tx_wr_i} - {2'b00, tx_pop};

            if (tx_pop) begin
                tbusy <= 1'b1;
                tbit  <= 4'd0;
                tcyc  <= 6'd0;
                tsh   <= txmem[trp];
                txd_o <= 1'b0;
            end else if (tbusy) begin
                if (tcyc == 6'd63) begin
                    tcyc <= 6'd0;
                    if (tbit == 4'd9) begin
                        tbusy <= 1'b0;
                        txd_o <= 1'b1;
                    end else begin
                        tbit <= tbit + 4'd1;
                        if (tbit == 4'd8)
                            txd_o <= 1'b1;
                        else
                            txd_o <= tsh[tbit[2:0]];
                    end
                end else begin
                    tcyc <= tcyc + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs2;
    rx_state_t  rstate;
    logic [3:0] rbit;
    logic [5:0] rcyc;
    logic [7:0] rsh;
    logic [7:0] rxmem [4];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;
    logic       rx_push;

    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);
    assign rx_data_o  = rxmem[rrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1   <= 1'b1;
            rxs2   <= 1'b1;
        end else begin
            rxs1   <= rxd_i;
            rxs2   <= rxs1;
        end
    end

    always_comb begin
        rx_push = 1'b0;
        if (rstate == RX_ACTIVE && rcyc == 6'd31 && rbit == 4'd9 && rxs2 && rcnt != 3'd4)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rstate <= RX_IDLE;
            rbit   <= 4'd0;
            rcyc   <= 6'd0;
            rsh    <= 8'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcnt   <= 3'd0;
        end else begin
            if (rx_push) begin
                rxmem[rwp] <= rsh;
                rwp        <= rwp + 2'd1;
            end
            if (rx_rd_i) rrp <= rrp + 2'd1;
            rcnt <= rcnt + {2'b00, rx_push} - {2'b00, rx_rd_i};

            case (rstate)
                RX_IDLE: begin
                    if (!rxs2) begin
                        rstate <= RX_ACTIVE;
                        rbit   <= 4'd0;
                        rcyc   <= 6'd0;
                    end
                end
                RX_ACTIVE: begin
                    if (rcyc == 6'd31) begin
                        case (rbit)
                            4'd0: begin
                                if (rxs2) rstate <= RX_IDLE; // false start
                            end
                            4'd1, 4'd2, 4'd3, 4'd4,
                            4'd5, 4'd6, 4'd7, 4'd8: begin
                                rsh[rbit[2:0] - 3'd1] <= rxs2;
                            end
                            4'd9: begin
                                rstate <= RX_IDLE;
                            end
                            default: rstate <= RX_IDLE;
                        endcase
                    end
                    if (rcyc == 6'd63) begin
                        rcyc <= 6'd0;
                        rbit <= rbit + 4'd1;
                    end else begin
                        rcyc <= rcyc + 6'd1;
                    end
                end
                default: rstate <= RX_IDLE;
            endcase
        end
    end

endmodule
