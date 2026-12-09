module uart_fifo_4x8 (
    input  logic       clk,
    input  logic       rst,
    input  logic       push,
    input  logic [7:0] din,
    input  logic       pop,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [4];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign dout    = mem[rp];
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;

    always_ff @(posedge clk) begin
        if (rst) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop) begin
                rp <= rp + 2'd1;
            end
            cnt <= cnt + {2'b00, do_push} - {2'b00, do_pop};
        end
    end
endmodule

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

    typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    // ---------------- Transmit ----------------
    tx_state_t  tx_st;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bidx;
    logic [7:0] tx_sh;

    logic [7:0] tx_head;
    logic       tx_empty;
    logic       tx_pop;
    logic       tx_full;

    assign tx_pop = (tx_st == TX_IDLE) && !cts_i && !tx_empty;
    assign tx_full_o = tx_full;

    uart_fifo_4x8 u_txfifo (
        .clk   (clk),
        .rst   (rst),
        .push  (tx_wr_i),
        .din   (tx_data_i),
        .pop   (tx_pop),
        .dout  (tx_head),
        .full  (tx_full),
        .empty (tx_empty)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st   <= TX_IDLE;
            txd_o   <= 1'b1;
            tx_cnt  <= 6'd0;
            tx_bidx <= 4'd0;
            tx_sh   <= 8'd0;
        end else begin
            case (tx_st)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_st   <= TX_BUSY;
                        txd_o   <= 1'b0;      // start bit
                        tx_sh   <= tx_head;
                        tx_cnt  <= 6'd0;
                        tx_bidx <= 4'd0;
                    end
                end
                TX_BUSY: begin
                    if (tx_cnt == 6'd63) begin
                        tx_cnt <= 6'd0;
                        if (tx_bidx == 4'd9) begin
                            // stop bit finished
                            tx_st <= TX_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tx_bidx <= tx_bidx + 4'd1;
                            if (tx_bidx < 4'd8) begin
                                txd_o <= tx_sh[0];
                                tx_sh <= {1'b0, tx_sh[7:1]};
                            end else begin
                                txd_o <= 1'b1;  // stop bit
                            end
                        end
                    end else begin
                        tx_cnt <= tx_cnt + 6'd1;
                    end
                end
                default: tx_st <= TX_IDLE;
            endcase
        end
    end

    // ---------------- Receive ----------------
    rx_state_t  rx_st;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bidx;
    logic [7:0] rx_sh;

    logic       rx_push;
    logic       rx_full;
    logic       rx_empty;
    logic [7:0] rx_head;

    assign rx_push = (rx_st == RX_BUSY) && (rx_cnt == 6'd31) && (rx_bidx == 4'd9);
    assign rts_o = rx_full;
    assign rx_empty_o = rx_empty;
    assign rx_data_o = rx_head;

    uart_fifo_4x8 u_rxfifo (
        .clk   (clk),
        .rst   (rst),
        .push  (rx_push),
        .din   (rx_sh),
        .pop   (rx_rd_i),
        .dout  (rx_head),
        .full  (rx_full),
        .empty (rx_empty)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st   <= RX_IDLE;
            rx_cnt  <= 6'd0;
            rx_bidx <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            case (rx_st)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        rx_st   <= RX_BUSY;
                        rx_cnt  <= 6'd0;
                        rx_bidx <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        if (rx_bidx >= 4'd1 && rx_bidx <= 4'd8) begin
                            rx_sh <= {rxd_i, rx_sh[7:1]};
                        end
                        if (rx_bidx == 4'd9) begin
                            rx_st <= RX_IDLE;
                        end
                    end else if (rx_cnt == 6'd63) begin
                        rx_bidx <= rx_bidx + 4'd1;
                    end
                end
                default: rx_st <= RX_IDLE;
            endcase
        end
    end

endmodule
