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

    // input synchronizers
    logic [1:0] rxd_sync, cts_sync;
    logic rxd_s, cts_s;
    assign rxd_s = rxd_sync[1];
    assign cts_s = cts_sync[1];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
            cts_sync <= 2'b11;
        end else begin
            rxd_sync <= {rxd_sync[0], rxd_i};
            cts_sync <= {cts_sync[0], cts_i};
        end
    end

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txm [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    typedef enum logic {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t tx_state;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       txd_r;

    logic tx_start, tx_push;
    assign tx_start = (tx_state == TX_IDLE) && !cts_s && (tx_cnt != 3'd0);
    assign tx_push  = tx_wr_i && (tx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= TX_IDLE;
            tx_tick  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 9'h1FF;
            txd_r    <= 1'b1;
        end else begin
            if (tx_push) begin
                txm[tx_wp] <= tx_data_i;
                tx_wp      <= tx_wp + 2'd1;
            end
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            case (tx_state)
                TX_IDLE: begin
                    txd_r <= 1'b1;
                    if (tx_start) begin
                        tx_state <= TX_BUSY;
                        tx_sh    <= {1'b1, txm[tx_rp]};
                        txd_r    <= 1'b0;
                        tx_bit   <= 4'd0;
                        tx_tick  <= 6'd0;
                    end
                end
                TX_BUSY: begin
                    tx_tick <= tx_tick + 6'd1;
                    if (tx_tick == 6'd63) begin
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                            txd_r    <= 1'b1;
                        end else begin
                            txd_r  <= tx_sh[0];
                            tx_sh  <= {1'b1, tx_sh[8:1]};
                            tx_bit <= tx_bit + 4'd1;
                        end
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    assign txd_o     = txd_r;
    assign tx_full_o = (tx_cnt == 3'd4);

    // ---------------- Receiver ----------------
    typedef enum logic {RX_IDLE, RX_RUN} rx_state_t;
    rx_state_t rx_state;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_done;
    logic [7:0] rx_byte;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_done  <= 1'b0;
            rx_byte  <= 8'd0;
        end else begin
            rx_done <= 1'b0;
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_s) begin
                        rx_state <= RX_RUN;
                        rx_tick  <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_RUN: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == ((rx_bit == 4'd0) ? 6'd31 : 6'd63)) begin
                        rx_tick <= 6'd0;
                        if (rx_bit == 4'd0) begin
                            if (rxd_s) rx_state <= RX_IDLE;
                            else       rx_bit   <= 4'd1;
                        end else if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                            rx_done  <= 1'b1;
                            rx_byte  <= rx_sh;
                        end else begin
                            rx_sh  <= {rxd_s, rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxm [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic rx_push, rx_pop;

    assign rx_push = rx_done && (rx_cnt != 3'd4);
    assign rx_pop  = rx_rd_i && (rx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
        end else begin
            if (rx_push) begin
                rxm[rx_wp] <= rx_byte;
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
