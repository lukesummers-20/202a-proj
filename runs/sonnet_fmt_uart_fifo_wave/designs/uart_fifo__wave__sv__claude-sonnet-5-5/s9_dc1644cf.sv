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

    // ---------------- TX ----------------
    typedef enum logic {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t   tx_state;

    logic [7:0]  tx_mem [4];
    logic [1:0]  tx_wp, tx_rp;
    logic [2:0]  tx_cnt;
    logic [7:0]  tx_sh;
    logic [5:0]  tx_baud;
    logic [3:0]  tx_idx;

    logic tx_wr, tx_start;
    assign tx_wr    = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_start = (tx_state == TX_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_sh    <= 8'hFF;
            tx_baud  <= 6'd0;
            tx_idx   <= 4'd0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_wr) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_wr} - {2'b00, tx_start};

            if (tx_start) begin
                tx_sh    <= tx_mem[tx_rp];
                tx_rp    <= tx_rp + 2'd1;
                tx_state <= TX_BUSY;
                txd_o    <= 1'b0;
                tx_baud  <= 6'd0;
                tx_idx   <= 4'd0;
            end else if (tx_state == TX_BUSY) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    if (tx_idx == 4'd9) begin
                        tx_state <= TX_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        tx_idx <= tx_idx + 4'd1;
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[7:1]};
                    end
                end
            end
        end
    end

    // ---------------- RX ----------------
    typedef enum logic {RX_IDLE, RX_BUSY} rx_state_t;
    rx_state_t   rx_state;

    logic        s1, s2, s_prev;
    logic [7:0]  rx_mem [4];
    logic [1:0]  rx_wp, rx_rp;
    logic [2:0]  rx_cnt;
    logic [7:0]  rx_sh;
    logic [5:0]  rx_baud;
    logic [3:0]  rx_idx;

    logic rx_rd, rx_wr;
    logic rx_sample;
    logic [5:0] rx_target;

    assign rx_rd      = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_target  = (rx_idx == 4'd0) ? 6'd31 : 6'd63;
    assign rx_sample  = (rx_state == RX_BUSY) && (rx_baud == rx_target);
    assign rx_wr      = rx_sample && (rx_idx == 4'd9) && s2 && (rx_cnt != 3'd4);

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            s1       <= 1'b1;
            s2       <= 1'b1;
            s_prev   <= 1'b1;
            rx_state <= RX_IDLE;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_sh    <= 8'd0;
            rx_baud  <= 6'd0;
            rx_idx   <= 4'd0;
        end else begin
            s1     <= rxd_i;
            s2     <= s1;
            s_prev <= s2;

            if (rx_wr) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_rd) rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_wr} - {2'b00, rx_rd};

            if (rx_state == RX_IDLE) begin
                if (s_prev && !s2) begin
                    rx_state <= RX_BUSY;
                    rx_baud  <= 6'd0;
                    rx_idx   <= 4'd0;
                end
            end else begin
                if (rx_sample) begin
                    rx_baud <= 6'd0;
                    if (rx_idx == 4'd0) begin
                        if (s2) rx_state <= RX_IDLE; // false start
                        else    rx_idx <= 4'd1;
                    end else if (rx_idx == 4'd9) begin
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_sh  <= {s2, rx_sh[7:1]};
                        rx_idx <= rx_idx + 4'd1;
                    end
                end else begin
                    rx_baud <= rx_baud + 6'd1;
                end
            end
        end
    end

endmodule
