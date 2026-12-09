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

    typedef enum logic [0:0] {
        TX_IDLE = 1'b0,
        TX_BUSY = 1'b1
    } tx_state_t;

    typedef enum logic [0:0] {
        RX_IDLE = 1'b0,
        RX_BUSY = 1'b1
    } rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wr;
    logic [1:0] tx_rd;
    logic [2:0] tx_cnt;
    logic       tx_push;
    logic       tx_pop;

    tx_state_t  tx_st;
    logic [5:0] tcnt;
    logic [3:0] bidx;
    logic [7:0] tsh;

    assign tx_push = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop  = (tx_st == TX_IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_comb begin
        tx_full_o = (tx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr  <= 2'd0;
            tx_rd  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_st  <= TX_IDLE;
            txd_o  <= 1'b1;
            tcnt   <= 6'd0;
            bidx   <= 4'd0;
            tsh    <= 8'd0;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wr] <= tx_data_i;
                tx_wr         <= tx_wr + 2'd1;
            end
            if (tx_pop) begin
                tx_rd <= tx_rd + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_push} - {2'b00, tx_pop};

            case (tx_st)
                TX_IDLE: begin
                    if (tx_pop) begin
                        tx_st <= TX_BUSY;
                        txd_o <= 1'b0;          // start bit
                        tsh   <= tx_mem[tx_rd];
                        bidx  <= 4'd0;
                        tcnt  <= 6'd0;
                    end
                end
                TX_BUSY: begin
                    if (tcnt == 6'd63) begin
                        tcnt <= 6'd0;
                        if (bidx == 4'd9) begin
                            tx_st <= TX_IDLE;   // stop bit done
                            txd_o <= 1'b1;
                        end else begin
                            bidx <= bidx + 4'd1;
                            if (bidx == 4'd8) begin
                                txd_o <= 1'b1;  // stop bit
                            end else begin
                                txd_o <= tsh[0];
                                tsh   <= tsh >> 1;
                            end
                        end
                    end else begin
                        tcnt <= tcnt + 6'd1;
                    end
                end
                default: tx_st <= TX_IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wr;
    logic [1:0] rx_rd;
    logic [2:0] rx_cnt;
    logic       rx_push;
    logic       rx_pop;
    logic       rx_done;

    rx_state_t  rx_st;
    logic [5:0] rcnt;
    logic [3:0] ridx;
    logic [7:0] rsh;

    assign rx_done = (rx_st == RX_BUSY) && (rcnt == 6'd31) && (ridx == 4'd9);
    assign rx_push = rx_done && (rx_cnt != 3'd4);
    assign rx_pop  = rx_rd_i && (rx_cnt != 3'd0);

    always_comb begin
        rx_empty_o = (rx_cnt == 3'd0);
        rts_o      = (rx_cnt == 3'd4);
        rx_data_o  = rx_mem[rx_rd];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr  <= 2'd0;
            rx_rd  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_st  <= RX_IDLE;
            rcnt   <= 6'd0;
            ridx   <= 4'd0;
            rsh    <= 8'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wr] <= rsh;
                rx_wr         <= rx_wr + 2'd1;
            end
            if (rx_pop) begin
                rx_rd <= rx_rd + 2'd1;
            end
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            case (rx_st)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        rx_st <= RX_BUSY;
                        rcnt  <= 6'd0;
                        ridx  <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    rcnt <= rcnt + 6'd1;
                    if (rcnt == 6'd31) begin
                        if (ridx >= 4'd1 && ridx <= 4'd8) begin
                            rsh <= {rxd_i, rsh[7:1]};
                        end
                    end
                    if (rcnt == 6'd31 && ridx == 4'd9) rx_st <= RX_IDLE; if (rcnt == 6'd63) begin
                        if (ridx == 4'd9) begin
                            rx_st <= RX_IDLE;
                        end else begin
                            ridx <= ridx + 4'd1;
                        end
                    end
                end
                default: rx_st <= RX_IDLE;
            endcase
        end
    end

endmodule
