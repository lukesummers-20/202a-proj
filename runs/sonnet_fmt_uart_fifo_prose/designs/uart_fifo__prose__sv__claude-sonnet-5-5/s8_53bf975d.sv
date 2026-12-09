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

    // ---------------- TX ----------------
    typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    tx_state_t   tx_state;

    logic [7:0]  tx_mem [0:3];
    logic [1:0]  tx_wptr, tx_rptr;
    logic [2:0]  tx_count;
    logic [5:0]  tx_cnt;
    logic [3:0]  tx_bit;
    logic [7:0]  tx_shift;
    logic        txd_q;

    logic tx_start;
    logic tx_last;

    always_comb begin
        tx_last  = (tx_state == TX_BUSY) && (tx_cnt == 6'd63) && (tx_bit == 4'd9);
        tx_start = ((tx_state == TX_IDLE) || tx_last) && (tx_count != 3'd0) && !cts_i;
    end

    assign txd_o     = txd_q;
    assign tx_full_o = (tx_count == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_wptr  <= 2'd0;
            tx_rptr  <= 2'd0;
            tx_count <= 3'd0;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_shift <= 8'd0;
            txd_q    <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wptr] <= tx_data_i;
                tx_wptr         <= tx_wptr + 2'd1;
            end
            tx_count <= tx_count + {2'b00, tx_wr_i} - {2'b00, tx_start};

            if (tx_state == TX_BUSY) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    if (tx_bit <= 4'd7) begin
                        txd_q    <= tx_shift[0];
                        tx_shift <= {1'b0, tx_shift[7:1]};
                        tx_bit   <= tx_bit + 4'd1;
                    end else if (tx_bit == 4'd8) begin
                        txd_q  <= 1'b1;
                        tx_bit <= tx_bit + 4'd1;
                    end else begin
                        tx_state <= TX_IDLE;
                        txd_q    <= 1'b1;
                    end
                end
            end

            if (tx_start) begin
                txd_q    <= 1'b0;
                tx_shift <= tx_mem[tx_rptr];
                tx_rptr  <= tx_rptr + 2'd1;
                tx_state <= TX_BUSY;
                tx_cnt   <= 6'd0;
                tx_bit   <= 4'd0;
            end
        end
    end

    // ---------------- RX ----------------
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_RUN = 1'b1} rx_state_t;
    rx_state_t   rx_state;

    logic [1:0]  rxd_sync;
    logic [7:0]  rx_mem [0:3];
    logic [1:0]  rx_wptr, rx_rptr;
    logic [2:0]  rx_count;
    logic [5:0]  rx_cnt;
    logic [3:0]  rx_bit;
    logic [7:0]  rx_shift;
    logic        rx_push;
    logic        rx_pop;

    always_comb begin
        rx_push = (rx_state == RX_RUN) && (rx_cnt == 6'd31) && (rx_bit == 4'd9)
                  && ((rx_count != 3'd4) || rx_rd_i);
        rx_pop  = rx_rd_i;
    end

    assign rx_data_o  = rx_mem[rx_rptr];
    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
            rx_state <= RX_IDLE;
            rx_wptr  <= 2'd0;
            rx_rptr  <= 2'd0;
            rx_count <= 3'd0;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_shift <= 8'd0;
        end else begin
            rxd_sync <= {rxd_sync[0], rxd_i};

            if (rx_push) begin
                rx_mem[rx_wptr] <= rx_shift;
                rx_wptr         <= rx_wptr + 2'd1;
            end
            if (rx_pop) begin
                rx_rptr <= rx_rptr + 2'd1;
            end
            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, rx_pop};

            case (rx_state)
                RX_IDLE: begin
                    if (rxd_sync[1] == 1'b0) begin
                        rx_state <= RX_RUN;
                        rx_cnt   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_RUN: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            rx_bit <= 4'd1;
                            if (rxd_sync[1]) rx_state <= RX_IDLE;
                        end else if (rx_bit <= 4'd8) begin
                            rx_shift <= {rxd_sync[1], rx_shift[7:1]};
                            rx_bit   <= rx_bit + 4'd1;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
