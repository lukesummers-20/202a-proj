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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    // synchronizers
    logic [1:0] rxd_s;
    logic [1:0] cts_s;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s <= 2'b11;
            cts_s <= 2'b11;
        end else begin
            rxd_s <= {rxd_s[0], rxd_i};
            cts_s <= {cts_s[0], cts_i};
        end
    end

    // ---------------- Transmit ----------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    tx_state_t  tx_state;
    logic [9:0] tx_sh;
    logic [3:0] tx_bit;
    logic [5:0] tx_baud;

    logic tx_start;
    logic tx_do_wr;

    assign tx_start  = (tx_state == T_IDLE) && (cts_s[1] == 1'b0) && (tx_cnt != 3'd0);
    assign tx_do_wr  = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = (tx_state == T_BUSY) ? tx_sh[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (tx_do_wr)
            tx_mem[tx_wp] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= T_IDLE;
            tx_sh    <= 10'h3FF;
            tx_bit   <= 4'd0;
            tx_baud  <= 6'd0;
        end else begin
            if (tx_do_wr) tx_wp <= tx_wp + 2'd1;
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + {2'b00, tx_do_wr} - {2'b00, tx_start};

            if (tx_start) begin
                tx_state <= T_BUSY;
                tx_sh    <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_bit   <= 4'd0;
                tx_baud  <= 6'd0;
            end else if (tx_state == T_BUSY) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= T_IDLE;
                    end else begin
                        tx_sh  <= {1'b1, tx_sh[9:1]};
                        tx_bit <= tx_bit + 4'd1;
                    end
                end
            end
        end
    end

    // ---------------- Receive ----------------
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    rx_state_t  rx_state;
    logic [7:0] rx_sh;
    logic [3:0] rx_bit;
    logic [5:0] rx_baud;

    logic       rx_push;
    logic       rx_pop;
    logic [7:0] rx_new;
    logic       rx_sample;

    assign rx_sample = (rx_state == R_BUSY) &&
                       (rx_baud == ((rx_bit == 4'd0) ? 6'd31 : 6'd63));
    assign rx_new    = rx_sh;
    assign rx_push   = rx_sample && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
    assign rx_pop    = rx_rd_i && (rx_cnt != 3'd0);

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rx_push)
            rx_mem[rx_wp] <= rx_new;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_state <= R_IDLE;
            rx_sh    <= 8'd0;
            rx_bit   <= 4'd0;
            rx_baud  <= 6'd0;
        end else begin
            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)  rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (rx_state == R_IDLE) begin
                if (rxd_s[1] == 1'b0) begin
                    rx_state <= R_BUSY;
                    rx_bit   <= 4'd0;
                    rx_baud  <= 6'd0;
                end
            end else begin
                if (rx_sample) begin
                    rx_baud <= 6'd0;
                    if (rx_bit == 4'd0) begin
                        if (rxd_s[1] != 1'b0)
                            rx_state <= R_IDLE;
                        else
                            rx_bit <= rx_bit + 4'd1;
                    end else if (rx_bit == 4'd9) begin
                        rx_state <= R_IDLE;
                    end else begin
                        rx_sh  <= {rxd_s[1], rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                    end
                end else begin
                    rx_baud <= rx_baud + 6'd1;
                end
            end
        end
    end

endmodule
