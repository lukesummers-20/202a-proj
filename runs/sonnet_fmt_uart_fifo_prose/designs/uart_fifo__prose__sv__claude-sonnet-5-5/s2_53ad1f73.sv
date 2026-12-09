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

    assign tx_full_o = (tx_cnt == 3'd4);

    // ---------------- TX FSM ----------------
    typedef enum logic {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t  tx_state;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    logic tx_can_start;
    logic tx_last;
    logic tx_start;

    assign tx_can_start = (tx_cnt != 3'd0) && !cts_i;
    assign tx_last      = (tx_state == TX_BUSY) && (tx_cyc == 6'd63) && (tx_bit == 4'd9);
    assign tx_start     = tx_can_start && ((tx_state == TX_IDLE) || tx_last);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= TX_IDLE;
            tx_cyc   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            // FIFO write
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_i, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            // Transmitter
            if (tx_start) begin
                tx_state <= TX_BUSY;
                tx_cyc   <= 6'd0;
                tx_bit   <= 4'd0;
                tx_sh    <= tx_mem[tx_rp];
                txd_o    <= 1'b0;
            end else if (tx_state == TX_BUSY) begin
                tx_cyc <= tx_cyc + 6'd1;
                if (tx_cyc == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= TX_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit < 4'd8) begin
                            txd_o <= tx_sh[0];
                            tx_sh <= {1'b0, tx_sh[7:1]};
                        end else begin
                            txd_o <= 1'b1;
                        end
                    end
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    // ---------------- RX FSM ----------------
    typedef enum logic {RX_IDLE, RX_RECV} rx_state_t;
    rx_state_t  rx_state;
    logic       rxd_m, rxd_s;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_push;
    logic rx_stop_sample;

    assign rx_stop_sample = (rx_state == RX_RECV) && (rx_bit == 4'd9) && (rx_cyc == 6'd63);
    assign rx_push        = rx_stop_sample && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_m    <= 1'b1;
            rxd_s    <= 1'b1;
            rx_state <= RX_IDLE;
            rx_cyc   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rxd_m <= rxd_i;
            rxd_s <= rxd_m;

            // FIFO
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_rd_i) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_rd_i})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase

            // Receiver
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_s) begin
                        rx_state <= RX_RECV;
                        rx_cyc   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_RECV: begin
                    rx_cyc <= rx_cyc + 6'd1;
                    if (rx_bit == 4'd0) begin
                        if (rx_cyc == 6'd31) begin
                            rx_cyc <= 6'd0;
                            rx_bit <= 4'd1;
                        end
                    end else if (rx_cyc == 6'd63) begin
                        if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                        end else begin
                            rx_sh  <= {rxd_s, rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end
                end
            endcase
        end
    end

endmodule
