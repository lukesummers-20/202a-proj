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

    // ------------------------------------------------------------------
    // Transmit path
    // ------------------------------------------------------------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_count;

    tx_state_t  tx_state;
    logic [3:0] tx_bit;
    logic [5:0] tx_cnt;
    logic [9:0] tx_frame;

    logic tx_pop;
    assign tx_pop = (tx_state == TX_IDLE) && !cts_i && (tx_count != 3'd0);
    assign tx_full_o = (tx_count == 3'd4);

    // Transmit FIFO data storage
    always_ff @(posedge clk) begin
        if (tx_wr_i) tx_mem[tx_wp] <= tx_data_i;
    end

    // Transmit FIFO control and frame engine
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_count <= 3'd0;
            tx_state <= TX_IDLE;
            tx_bit   <= 4'd0;
            tx_cnt   <= 6'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_wr_i) tx_wp <= tx_wp + 2'd1;
            if (tx_pop)  tx_rp <= tx_rp + 2'd1;

            if (tx_wr_i && !tx_pop)
                tx_count <= tx_count + 3'd1;
            else if (!tx_wr_i && tx_pop)
                tx_count <= tx_count - 3'd1;

            case (tx_state)
                TX_IDLE: begin
                    if (tx_pop) begin
                        tx_state <= TX_BUSY;
                        tx_frame <= {1'b1, tx_mem[tx_rp], 1'b0};
                        tx_cnt   <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                TX_BUSY: begin
                    if (tx_cnt == 6'd63) begin
                        tx_cnt <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                            tx_bit   <= 4'd0;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                        end
                    end else begin
                        tx_cnt <= tx_cnt + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    always_comb begin
        if (tx_state == TX_BUSY)
            txd_o = tx_frame[tx_bit];
        else
            txd_o = 1'b1;
    end

    // ------------------------------------------------------------------
    // Receive path
    // ------------------------------------------------------------------
    logic [1:0] rx_sync;
    logic       rx_s;

    always_ff @(posedge clk) begin
        if (rst) rx_sync <= 2'b11;
        else     rx_sync <= {rx_sync[0], rxd_i};
    end
    assign rx_s = rx_sync[1];

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_count;

    rx_state_t  rx_state;
    logic [3:0] rx_bit;
    logic [5:0] rx_cnt;
    logic [7:0] rx_shift;

    logic rx_push;
    logic rx_pop;

    assign rx_push = (rx_state == RX_BUSY) && (rx_cnt == 6'd31) &&
                     (rx_bit == 4'd9) && (rx_count != 3'd4);
    assign rx_pop  = rx_rd_i && (rx_count != 3'd0);

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);

    // Receive FIFO data storage
    always_ff @(posedge clk) begin
        if (rx_push) rx_mem[rx_wp] <= rx_shift;
    end

    // Receive FIFO control and frame engine
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
            rx_state <= RX_IDLE;
            rx_bit   <= 4'd0;
            rx_cnt   <= 6'd0;
            rx_shift <= 8'd0;
        end else begin
            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)  rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_pop)
                rx_count <= rx_count + 3'd1;
            else if (!rx_push && rx_pop)
                rx_count <= rx_count - 3'd1;

            case (rx_state)
                RX_IDLE: begin
                    if (!rx_s) begin
                        rx_state <= RX_BUSY;
                        rx_cnt   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    if (rx_cnt == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            if (rx_s) begin
                                // false start: abort
                                rx_state <= RX_IDLE;
                            end
                        end else if (rx_bit <= 4'd8) begin
                            rx_shift <= {rx_s, rx_shift[7:1]};
                        end
                    end

                    if (rx_cnt == 6'd63 || (rx_cnt == 6'd31 && rx_bit == 4'd9)) begin
                        rx_cnt <= 6'd0;
                        if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                            rx_bit   <= 4'd0;
                        end else begin
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
