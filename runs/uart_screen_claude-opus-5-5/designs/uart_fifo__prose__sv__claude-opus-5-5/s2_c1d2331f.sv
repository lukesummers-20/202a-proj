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

    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;

    // ---------------- TX FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt_f;
    logic       tx_pop;

    // ---------------- TX engine ----------------
    tx_state_t  tx_state;
    logic [5:0] tx_baud;
    logic [3:0] tx_bit;
    logic [8:0] tx_shift;
    logic       cts_meta, cts_sync;
    logic       tx_can_start;

    assign tx_full_o    = (tx_cnt_f == 3'd4);
    assign tx_can_start = (tx_cnt_f != 3'd0) && !cts_sync;

    always_comb begin
        tx_pop = 1'b0;
        if (tx_state == TX_IDLE)
            tx_pop = tx_can_start;
        else if (tx_baud == 6'd63 && tx_bit == 4'd9)
            tx_pop = tx_can_start;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= '0;
            tx_rp    <= '0;
            tx_cnt_f <= '0;
            cts_meta <= 1'b1;
            cts_sync <= 1'b1;
            tx_state <= TX_IDLE;
            tx_baud  <= '0;
            tx_bit   <= '0;
            tx_shift <= '1;
            txd_o    <= 1'b1;
        end else begin
            cts_meta <= cts_i;
            cts_sync <= cts_meta;

            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_i, tx_pop})
                2'b10:   tx_cnt_f <= tx_cnt_f + 3'd1;
                2'b01:   tx_cnt_f <= tx_cnt_f - 3'd1;
                default: tx_cnt_f <= tx_cnt_f;
            endcase

            if (tx_pop) begin
                tx_state <= TX_BUSY;
                txd_o    <= 1'b0;
                tx_shift <= {1'b1, tx_mem[tx_rp]};
                tx_baud  <= '0;
                tx_bit   <= '0;
            end else if (tx_state == TX_BUSY) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= TX_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        txd_o    <= tx_shift[0];
                        tx_shift <= {1'b1, tx_shift[8:1]};
                        tx_bit   <= tx_bit + 4'd1;
                    end
                end
            end else begin
                txd_o <= 1'b1;
            end
        end
    end

    // ---------------- RX engine ----------------
    logic       rx_meta, rx_sync;
    rx_state_t  rx_state;
    logic [5:0] rx_baud;
    logic [2:0] rx_bit;
    logic [7:0] rx_shift;
    logic       rx_push;

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt_f;
    logic       rx_do_push, rx_do_pop;

    assign rx_push    = (rx_state == RX_STOP) && (rx_baud == 6'd63) && rx_sync;
    assign rx_do_push = rx_push && (rx_cnt_f != 3'd4);
    assign rx_do_pop  = rx_rd_i && (rx_cnt_f != 3'd0);
    assign rx_empty_o = (rx_cnt_f == 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_meta  <= 1'b1;
            rx_sync  <= 1'b1;
            rx_state <= RX_IDLE;
            rx_baud  <= '0;
            rx_bit   <= '0;
            rx_shift <= '0;
            rx_wp    <= '0;
            rx_rp    <= '0;
            rx_cnt_f <= '0;
            rts_o    <= 1'b0;
        end else begin
            rx_meta <= rxd_i;
            rx_sync <= rx_meta;

            case (rx_state)
                RX_IDLE: begin
                    rx_baud <= '0;
                    if (!rx_sync) rx_state <= RX_START;
                end
                RX_START: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd31) begin
                        rx_baud <= '0;
                        rx_bit  <= '0;
                        rx_state <= rx_sync ? RX_IDLE : RX_DATA;
                    end
                end
                RX_DATA: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) begin
                        rx_shift <= {rx_sync, rx_shift[7:1]};
                        rx_bit   <= rx_bit + 3'd1;
                        if (rx_bit == 3'd7) rx_state <= RX_STOP;
                    end
                end
                RX_STOP: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) begin
                        rx_state <= RX_IDLE;
                        rx_baud  <= '0;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            if (rx_do_push) begin
                rx_mem[rx_wp] <= rx_shift;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_do_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_do_push, rx_do_pop})
                2'b10:   rx_cnt_f <= rx_cnt_f + 3'd1;
                2'b01:   rx_cnt_f <= rx_cnt_f - 3'd1;
                default: rx_cnt_f <= rx_cnt_f;
            endcase

            rts_o <= (rx_cnt_f == 3'd4);
        end
    end

endmodule
