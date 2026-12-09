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

    typedef enum logic {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

    // ---------------- TX FIFO ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    // ---------------- TX engine ----------------
    state_t     tx_state;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [9:0] tx_sh;
    logic       txd_r;

    logic tx_start, tx_wr_ok;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_start  = (tx_state == S_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_wr_ok  = tx_wr_i && (tx_cnt != 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (tx_wr_ok) txmem[tx_wp] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= S_IDLE;
            tx_tick  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 10'h3FF;
            txd_r    <= 1'b1;
        end else begin
            if (tx_wr_ok) tx_wp <= tx_wp + 2'd1;
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_ok, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            if (tx_state == S_IDLE) begin
                if (tx_start) begin
                    tx_state <= S_BUSY;
                    tx_tick  <= 6'd0;
                    tx_bit   <= 4'd0;
                    tx_sh    <= {1'b1, txmem[tx_rp], 1'b0};
                    txd_r    <= 1'b0;
                end
            end else begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= S_IDLE;
                        txd_r    <= 1'b1;
                        tx_sh    <= 10'h3FF;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        tx_sh  <= {1'b1, tx_sh[9:1]};
                        txd_r  <= tx_sh[1];
                    end
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push, rx_pop;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];

    // ---------------- RX engine ----------------
    state_t     rx_state;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rxd_m, rxd_s;

    assign rx_push = (rx_state == S_BUSY) && (rx_tick == 6'd31) &&
                     (rx_bit == 4'd9) && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rx_push) rxmem[rx_wp] <= rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_m    <= 1'b1;
            rxd_s    <= 1'b1;
            rx_state <= S_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rxd_m <= rxd_i;
            rxd_s <= rxd_m;

            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)  rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase

            if (rx_state == S_IDLE) begin
                if (!rxd_s) begin
                    rx_state <= S_BUSY;
                    rx_tick  <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_tick <= rx_tick + 6'd1;
                if (rx_tick == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        if (rxd_s) rx_state <= S_IDLE; // false start
                        else       rx_bit   <= 4'd1;
                    end else if (rx_bit == 4'd9) begin
                        rx_state <= S_IDLE;
                        rx_bit   <= 4'd0;
                    end else begin
                        rx_sh  <= {rxd_s, rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                    end
                end
            end
        end
    end

endmodule
