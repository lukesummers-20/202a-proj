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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_pop;

    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= '0;
            tx_rp  <= '0;
            tx_cnt <= '0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_i, tx_pop})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    // ---------------- CTS sync ----------------
    logic cts_m, cts_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            cts_m <= 1'b1;
            cts_s <= 1'b1;
        end else begin
            cts_m <= cts_i;
            cts_s <= cts_m;
        end
    end

    // ---------------- TX engine ----------------
    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t  tx_state;
    logic [5:0] tx_baud;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;

    assign tx_pop = (tx_state == TX_IDLE) && (tx_cnt != 3'd0) && !cts_s;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_baud  <= '0;
            tx_bit   <= '0;
            tx_sh    <= '1;
            txd_o    <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        txd_o    <= 1'b0;
                        tx_sh    <= {1'b1, tx_mem[tx_rp]};
                        tx_baud  <= '0;
                        tx_bit   <= '0;
                        tx_state <= TX_BUSY;
                    end
                end
                TX_BUSY: begin
                    tx_baud <= tx_baud + 6'd1;
                    if (tx_baud == 6'd63) begin
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                            txd_o    <= 1'b1;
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

    // ---------------- RXD sync ----------------
    logic rxd_m, rxd_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_m <= 1'b1;
            rxd_s <= 1'b1;
        end else begin
            rxd_m <= rxd_i;
            rxd_s <= rxd_m;
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push;
    logic [7:0] rx_byte;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rts_o      = (rx_cnt == 3'd4);

    logic rx_pop;
    assign rx_pop = rx_rd_i && (rx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= '0;
            rx_rp  <= '0;
            rx_cnt <= '0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_byte;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

    // ---------------- RX engine ----------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t  rx_state;
    logic [5:0] rx_baud;
    logic [2:0] rx_bit;
    logic [7:0] rx_sh;

    assign rx_byte = rx_sh;
    assign rx_push = (rx_state == RX_STOP) && (rx_baud == 6'd63) && rxd_s && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_baud  <= '0;
            rx_bit   <= '0;
            rx_sh    <= '0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    rx_baud <= '0;
                    if (!rxd_s) rx_state <= RX_START;
                end
                RX_START: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd30) begin
                        rx_baud <= '0;
                        rx_bit  <= '0;
                        if (!rxd_s) rx_state <= RX_DATA;
                        else        rx_state <= RX_IDLE;
                    end
                end
                RX_DATA: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) begin
                        rx_sh  <= {rxd_s, rx_sh[7:1]};
                        rx_bit <= rx_bit + 3'd1;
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
        end
    end

endmodule
