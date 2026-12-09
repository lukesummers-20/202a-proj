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

    typedef enum logic {S_IDLE = 1'b0, S_ACTIVE = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_rp, tx_wp;
    logic [2:0] tx_cnt;

    state_t     tx_state;
    logic [5:0] tx_baud;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    logic tx_start;
    assign tx_start  = (tx_state == S_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_rp    <= 2'd0;
            tx_wp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= S_IDLE;
            tx_baud  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'hFF;
            txd_o    <= 1'b1;
        end else begin
            // FIFO write
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_wr_i && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_start)
                tx_cnt <= tx_cnt - 3'd1;

            if (tx_start) begin
                tx_rp    <= tx_rp + 2'd1;
                tx_sh    <= tx_mem[tx_rp];
                tx_state <= S_ACTIVE;
                tx_baud  <= 6'd0;
                tx_bit   <= 4'd0;
                txd_o    <= 1'b0;
            end else if (tx_state == S_ACTIVE) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    tx_baud <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_state <= S_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[7:1]};
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [4];
    logic [1:0] rx_rp, rx_wp;
    logic [2:0] rx_cnt;

    logic rx_s1, rx_s2;
    state_t     rx_state;
    logic [5:0] rx_baud;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_comb begin
        rx_push = (rx_state == S_ACTIVE) && (rx_bit == 4'd9) &&
                  (rx_baud == 6'd63) && (rx_cnt < 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_state <= S_IDLE;
            rx_baud  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_rp    <= 2'd0;
            rx_wp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_rd_i)
                rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_rd_i)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_rd_i)
                rx_cnt <= rx_cnt - 3'd1;

            if (rx_state == S_IDLE) begin
                if (!rx_s2) begin
                    rx_state <= S_ACTIVE;
                    rx_baud  <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_baud <= rx_baud + 6'd1;
                if (rx_bit == 4'd0) begin
                    if (rx_baud == 6'd31) begin
                        rx_baud <= 6'd0;
                        if (rx_s2) begin
                            rx_state <= S_IDLE; // false start
                        end else begin
                            rx_bit <= 4'd1;
                        end
                    end
                end else if (rx_baud == 6'd63) begin
                    rx_baud <= 6'd0;
                    if (rx_bit == 4'd9) begin
                        rx_state <= S_IDLE;
                    end else begin
                        rx_sh  <= {rx_s2, rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                    end
                end
            end
        end
    end

endmodule
