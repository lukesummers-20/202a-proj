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

    typedef enum logic {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    typedef enum logic {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    // ---------------- TX FIFO ----------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt_f;

    tx_state_t  tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       tx_q;

    logic tx_last, tx_free, tx_start, tx_wr_ok;

    always_comb begin
        tx_last   = (tx_state == TX_BUSY) && (tx_bit == 4'd9) && (tx_cnt == 6'd63);
        tx_free   = (tx_state == TX_IDLE) || tx_last;
        tx_start  = tx_free && !cts_i && (tx_cnt_f != 3'd0);
        tx_wr_ok  = tx_wr_i && (tx_cnt_f != 3'd4 || tx_start);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt_f <= 3'd0;
            tx_state <= TX_IDLE;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 9'h1FF;
            tx_q     <= 1'b1;
        end else begin
            if (tx_wr_ok) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_ok, tx_start})
                2'b10:   tx_cnt_f <= tx_cnt_f + 3'd1;
                2'b01:   tx_cnt_f <= tx_cnt_f - 3'd1;
                default: tx_cnt_f <= tx_cnt_f;
            endcase

            if (tx_start) begin
                tx_state <= TX_BUSY;
                tx_q     <= 1'b0;
                tx_sh    <= {1'b1, tx_mem[tx_rp]};
                tx_cnt   <= 6'd0;
                tx_bit   <= 4'd0;
            end else if (tx_state == TX_BUSY) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= TX_IDLE;
                        tx_q     <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        tx_q   <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[8:1]};
                    end
                end
            end
        end
    end

    assign txd_o     = tx_q;
    assign tx_full_o = (tx_cnt_f == 3'd4);

    // ---------------- RX ----------------
    logic       rxs1, rxs;
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt_f;

    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_push, rx_pop;

    always_comb begin
        rx_pop  = rx_rd_i && (rx_cnt_f != 3'd0);
        rx_push = (rx_state == RX_BUSY) && (rx_cnt == 6'd0) && (rx_bit == 4'd9)
                  && rxs && (rx_cnt_f != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1     <= 1'b1;
            rxs      <= 1'b1;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt_f <= 3'd0;
            rx_state <= RX_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_cnt_f <= rx_cnt_f + 3'd1;
                2'b01:   rx_cnt_f <= rx_cnt_f - 3'd1;
                default: rx_cnt_f <= rx_cnt_f;
            endcase

            case (rx_state)
                RX_IDLE: begin
                    if (!rxs) begin
                        rx_state <= RX_BUSY;
                        rx_cnt   <= 6'd31;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    if (rx_cnt == 6'd0) begin
                        rx_cnt <= 6'd63;
                        if (rx_bit == 4'd0) begin
                            if (rxs) rx_state <= RX_IDLE; // glitch
                            else     rx_bit   <= 4'd1;
                        end else if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                        end else begin
                            rx_sh  <= {rxs, rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end else begin
                        rx_cnt <= rx_cnt - 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt_f == 3'd0);
    assign rts_o      = (rx_cnt_f == 3'd4);

endmodule
