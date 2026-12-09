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

    typedef enum logic {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    // ---------------- TX ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wptr, tx_rptr;
    logic [2:0] tx_count;
    tx_state_t  tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    logic tx_wr, tx_start;

    always_comb begin
        tx_wr = tx_wr_i && (tx_count != 3'd4);
        tx_start = !cts_i && (tx_count != 3'd0) &&
                   ((tx_state == T_IDLE) ||
                    (tx_cnt == 6'd63 && tx_bit == 4'd9));
    end

    assign tx_full_o = (tx_count == 3'd4);

    always_ff @(posedge clk) begin
        if (tx_wr) tx_mem[tx_wptr] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txd_o    <= 1'b1;
            tx_state <= T_IDLE;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            tx_wptr  <= 2'd0;
            tx_rptr  <= 2'd0;
            tx_count <= 3'd0;
        end else begin
            if (tx_wr) tx_wptr <= tx_wptr + 2'd1;
            case ({tx_wr, tx_start})
                2'b10:   tx_count <= tx_count + 3'd1;
                2'b01:   tx_count <= tx_count - 3'd1;
                default: tx_count <= tx_count;
            endcase

            if (tx_state == T_BUSY) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= T_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8) begin
                            txd_o <= 1'b1;
                        end else begin
                            txd_o <= tx_sh[0];
                            tx_sh <= {1'b0, tx_sh[7:1]};
                        end
                    end
                end
            end

            if (tx_start) begin
                tx_state <= T_BUSY;
                txd_o    <= 1'b0;
                tx_sh    <= tx_mem[tx_rptr];
                tx_cnt   <= 6'd0;
                tx_bit   <= 4'd0;
                tx_rptr  <= tx_rptr + 2'd1;
            end
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wptr, rx_rptr;
    logic [2:0] rx_count;
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rxd_s1, rxd_s2;

    logic rx_push, rx_pop;

    always_comb begin
        rx_push = (rx_state == R_BUSY) && (rx_cnt == 6'd31) &&
                  (rx_bit == 4'd9) && (rx_count != 3'd4);
        rx_pop  = rx_rd_i && (rx_count != 3'd0);
    end

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rptr];

    always_ff @(posedge clk) begin
        if (rx_push) rx_mem[rx_wptr] <= rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1   <= 1'b1;
            rxd_s2   <= 1'b1;
            rx_state <= R_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wptr  <= 2'd0;
            rx_rptr  <= 2'd0;
            rx_count <= 3'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (rx_push) rx_wptr <= rx_wptr + 2'd1;
            if (rx_pop)  rx_rptr <= rx_rptr + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_count <= rx_count + 3'd1;
                2'b01:   rx_count <= rx_count - 3'd1;
                default: rx_count <= rx_count;
            endcase

            if (rx_state == R_IDLE) begin
                if (!rxd_s2) begin
                    rx_state <= R_BUSY;
                    rx_cnt   <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
                if (rx_cnt == 6'd31) begin
                    if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                        rx_sh <= {rxd_s2, rx_sh[7:1]};
                    if (rx_bit == 4'd9)
                        rx_state <= R_IDLE;
                end
                if (rx_cnt == 6'd63) begin
                    rx_bit <= rx_bit + 4'd1;
                end
            end
        end
    end

endmodule
