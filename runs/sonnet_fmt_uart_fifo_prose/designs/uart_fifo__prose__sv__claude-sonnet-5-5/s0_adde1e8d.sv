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

    // ---------------- TX ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    state_t     tx_state;
    logic [5:0] tx_baud;
    logic [3:0] tx_bit;
    logic [9:0] tx_sh;

    logic tx_end;
    logic tx_start;
    logic tx_push;

    always_comb begin
        tx_end   = (tx_state == S_BUSY) && (tx_baud == 6'd63) && (tx_bit == 4'd9);
        tx_start = ((tx_state == S_IDLE) || tx_end) && (tx_cnt != 3'd0) && !cts_i;
        tx_push  = tx_wr_i && (tx_cnt != 3'd4);
    end

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = (tx_state == S_BUSY) ? tx_sh[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= S_IDLE;
            tx_baud  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 10'h3FF;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            if (tx_start) begin
                tx_state <= S_BUSY;
                tx_sh    <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_baud  <= 6'd0;
                tx_bit   <= 4'd0;
            end else if (tx_state == S_BUSY) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    tx_sh  <= {1'b1, tx_sh[9:1]};
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit == 4'd9) tx_state <= S_IDLE;
                end
            end
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    logic       rxd_s1, rxd_s2;
    state_t     rx_state;
    logic [5:0] rx_baud;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic       rx_hit;
    logic       rx_push;
    logic       rx_pop;

    always_comb begin
        rx_hit  = (rx_state == S_BUSY) &&
                  (rx_baud == ((rx_bit == 4'd0) ? 6'd31 : 6'd63));
        rx_push = rx_hit && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
        rx_pop  = rx_rd_i && (rx_cnt != 3'd0);
    end

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1   <= 1'b1;
            rxd_s2   <= 1'b1;
            rx_state <= S_IDLE;
            rx_baud  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (rx_state == S_IDLE) begin
                if (!rxd_s2) begin
                    rx_state <= S_BUSY;
                    rx_baud  <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                if (rx_hit) begin
                    rx_baud <= 6'd0;
                    rx_bit  <= rx_bit + 4'd1;
                    if (rx_bit != 4'd0 && rx_bit != 4'd9)
                        rx_sh <= {rxd_s2, rx_sh[7:1]};
                    if (rx_bit == 4'd9) rx_state <= S_IDLE;
                end else begin
                    rx_baud <= rx_baud + 6'd1;
                end
            end

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
