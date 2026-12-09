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

    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;

    logic tx_pop;
    logic tx_push;

    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop    = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (tx_push)
            tx_mem[tx_wp] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 9'h1FF;
            txd_o   <= 1'b1;
        end else begin
            if (tx_push) tx_wp <= tx_wp + 2'd1;
            if (tx_pop)  tx_rp <= tx_rp + 2'd1;
            if (tx_push && !tx_pop)      tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_push && tx_pop) tx_cnt <= tx_cnt - 3'd1;

            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    txd_o   <= 1'b0;
                    tx_sh   <= {1'b1, tx_mem[tx_rp]};
                    tx_tick <= 6'd63;
                    tx_bit  <= 4'd0;
                end
            end else begin
                if (tx_tick == 6'd0) begin
                    tx_tick <= 6'd63;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[8:1]};
                        tx_bit <= tx_bit + 4'd1;
                    end
                end else begin
                    tx_tick <= tx_tick - 6'd1;
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    logic rx_push;
    logic rx_pop;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    // ---------------- Receiver ----------------
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_RUN = 1'b1} rx_state_t;
    rx_state_t  rx_state;
    logic       rxd_s;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_done;

    assign rx_done = (rx_state == RX_RUN) && (rx_tick == 6'd0) && (rx_bit == 4'd9);
    assign rx_push = rx_done && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rx_push)
            rx_mem[rx_wp] <= rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s    <= 1'b1;
            rx_state <= RX_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rxd_s <= rxd_i;

            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)  rx_rp <= rx_rp + 2'd1;
            if (rx_push && !rx_pop)      rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop) rx_cnt <= rx_cnt - 3'd1;

            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_s) begin
                        rx_state <= RX_RUN;
                        rx_tick  <= 6'd31;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_RUN: begin
                    if (rx_tick == 6'd0) begin
                        rx_tick <= 6'd63;
                        if (rx_bit == 4'd0) begin
                            if (rxd_s) rx_state <= RX_IDLE;
                            else       rx_bit <= 4'd1;
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh  <= {rxd_s, rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_tick <= rx_tick - 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
