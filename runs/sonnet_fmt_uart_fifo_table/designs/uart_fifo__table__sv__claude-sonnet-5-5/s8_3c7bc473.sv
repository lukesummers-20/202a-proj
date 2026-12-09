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

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] tx_wptr, tx_rptr;
    logic [2:0] tx_cnt;

    logic       tx_busy;
    logic [9:0] tx_sh;
    logic [5:0] tx_bcnt;
    logic [3:0] tx_bidx;

    logic tx_start, tx_wr_en;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_wr_en  = tx_wr_i && (tx_cnt != 3'd4);
    assign txd_o     = tx_busy ? tx_sh[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr <= 2'd0;
            tx_rptr <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_sh   <= 10'h3FF;
            tx_bcnt <= 6'd0;
            tx_bidx <= 4'd0;
        end else begin
            if (tx_wr_en) begin
                txmem[tx_wptr] <= tx_data_i;
                tx_wptr <= tx_wptr + 2'd1;
            end
            if (tx_start) begin
                tx_rptr <= tx_rptr + 2'd1;
                tx_sh   <= {1'b1, txmem[tx_rptr], 1'b0};
                tx_busy <= 1'b1;
                tx_bcnt <= 6'd0;
                tx_bidx <= 4'd0;
            end else if (tx_busy) begin
                tx_bcnt <= tx_bcnt + 6'd1;
                if (tx_bcnt == 6'd63) begin
                    tx_sh   <= {1'b1, tx_sh[9:1]};
                    tx_bidx <= tx_bidx + 4'd1;
                    if (tx_bidx == 4'd9) tx_busy <= 1'b0;
                end
            end
            case ({tx_wr_en, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_RECV = 1'b1} rx_state_t;
    rx_state_t rx_state;

    logic       rx_s1, rx_s2;
    logic [5:0] rx_bcnt;
    logic [3:0] rx_bidx;
    logic [7:0] rx_sh;

    logic [7:0] rxmem [4];
    logic [1:0] rx_wptr, rx_rptr;
    logic [2:0] rx_cnt;

    logic rx_push, rx_pop;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_data_o  = rxmem[rx_rptr];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_comb begin
        rx_push = 1'b0;
        if (rx_state == RX_RECV && rx_bcnt == 6'd31 && rx_bidx == 4'd9 && rx_cnt != 3'd4)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_state <= RX_IDLE;
            rx_bcnt  <= 6'd0;
            rx_bidx  <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wptr  <= 2'd0;
            rx_rptr  <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            case (rx_state)
                RX_IDLE: begin
                    if (!rx_s2) begin
                        rx_state <= RX_RECV;
                        rx_bcnt  <= 6'd0;
                        rx_bidx  <= 4'd0;
                    end
                end
                RX_RECV: begin
                    rx_bcnt <= rx_bcnt + 6'd1;
                    if (rx_bcnt == 6'd31) begin
                        rx_bidx <= rx_bidx + 4'd1;
                        if (rx_bidx == 4'd0) begin
                            if (rx_s2) rx_state <= RX_IDLE; // false start
                        end else if (rx_bidx <= 4'd8) begin
                            rx_sh <= {rx_s2, rx_sh[7:1]};
                        end else begin
                            rx_state <= RX_IDLE; // stop bit sampled
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            if (rx_push) begin
                rxmem[rx_wptr] <= rx_sh;
                rx_wptr <= rx_wptr + 2'd1;
            end
            if (rx_pop) rx_rptr <= rx_rptr + 2'd1;

            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
