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

    // ---------------- Transmit side ----------------
    typedef enum logic {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;

    tx_state_t       tx_state;
    logic [7:0]      tx_mem [4];
    logic [1:0]      tx_wp, tx_rp;
    logic [2:0]      tx_cnt;
    logic [9:0]      tx_sh;
    logic [5:0]      tx_baud;
    logic [3:0]      tx_bit;
    logic            txd_r;
    logic            tx_start, tx_wr;

    assign tx_start  = (tx_state == T_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_wr     = tx_wr_i && (tx_cnt != 3'd4 || tx_start);
    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= T_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_sh    <= 10'h3FF;
            tx_baud  <= 6'd0;
            tx_bit   <= 4'd0;
            txd_r    <= 1'b1;
        end else begin
            if (tx_wr) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            case ({tx_wr, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            if (tx_start) begin
                tx_state <= T_BUSY;
                tx_sh    <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_rp    <= tx_rp + 2'd1;
                tx_baud  <= 6'd0;
                tx_bit   <= 4'd0;
                txd_r    <= 1'b0;
            end else if (tx_state == T_BUSY) begin
                if (tx_baud == 6'd63) begin
                    tx_baud <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_state <= T_IDLE;
                        txd_r    <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_r  <= tx_sh[tx_bit + 4'd1];
                    end
                end else begin
                    tx_baud <= tx_baud + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    typedef enum logic [1:0] {R_IDLE, R_START, R_DATA, R_STOP} rx_state_t;

    rx_state_t  rx_state;
    logic       rx_s1, rx_s2;
    logic [5:0] rx_baud;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push, rx_pop;

    assign rx_push    = (rx_state == R_STOP) && (rx_baud == 6'd63) && (rx_cnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_state <= R_IDLE;
            rx_baud  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            case (rx_state)
                R_IDLE: begin
                    rx_baud <= 6'd0;
                    rx_bit  <= 4'd0;
                    if (!rx_s2) rx_state <= R_START;
                end
                R_START: begin
                    if (rx_baud == 6'd31) begin
                        rx_baud <= 6'd0;
                        if (!rx_s2) rx_state <= R_DATA;
                        else        rx_state <= R_IDLE;
                    end else begin
                        rx_baud <= rx_baud + 6'd1;
                    end
                end
                R_DATA: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) begin
                        rx_sh  <= {rx_s2, rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                        if (rx_bit == 4'd7) rx_state <= R_STOP;
                    end
                end
                R_STOP: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) rx_state <= R_IDLE;
                end
                default: rx_state <= R_IDLE;
            endcase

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
