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

    // ---------------- TX FIFO ----------------
    logic [7:0] txm [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    typedef enum logic {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t tx_state;

    logic       tx_pop, tx_push;
    logic [5:0] tx_div;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;

    assign tx_pop  = (tx_state == TX_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_push = tx_wr_i && (tx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= TX_IDLE;
            tx_div   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 9'h1FF;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                txm[tx_wp] <= tx_data_i;
                tx_wp      <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_pop})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            case (tx_state)
                TX_IDLE: begin
                    if (tx_pop) begin
                        tx_state <= TX_BUSY;
                        txd_o    <= 1'b0;
                        tx_sh    <= {1'b1, txm[tx_rp]};
                        tx_div   <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                TX_BUSY: begin
                    tx_div <= tx_div + 6'd1;
                    if (tx_div == 6'd63) begin
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                        end else begin
                            txd_o  <= tx_sh[0];
                            tx_sh  <= {1'b1, tx_sh[8:1]};
                            tx_bit <= tx_bit + 4'd1;
                        end
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    // ---------------- RX ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_s1, rx_s2;

    typedef enum logic {RX_IDLE, RX_RUN} rx_state_t;
    rx_state_t rx_state;
    logic [5:0] rx_div;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_push, rx_pop;
    assign rx_pop = rx_rd_i && (rx_cnt != 3'd0);

    always_comb begin
        rx_push = 1'b0;
        if (rx_state == RX_RUN && rx_div == 6'd63 && rx_bit == 4'd9 &&
            rx_s2 && rx_cnt != 3'd4)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_state <= RX_IDLE;
            rx_div   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            case (rx_state)
                RX_IDLE: begin
                    if (!rx_s2) begin
                        rx_state <= RX_RUN;
                        rx_div   <= 6'd33;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_RUN: begin
                    rx_div <= rx_div + 6'd1;
                    if (rx_div == 6'd63) begin
                        rx_bit <= rx_bit + 4'd1;
                        if (rx_bit == 4'd0) begin
                            if (rx_s2) rx_state <= RX_IDLE; // glitch guard
                        end else if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                        end else begin
                            rx_sh <= {rx_s2, rx_sh[7:1]};
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            if (rx_push) begin
                rxm[rx_wp] <= rx_sh;
                rx_wp      <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

    assign rx_data_o  = rxm[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

endmodule
