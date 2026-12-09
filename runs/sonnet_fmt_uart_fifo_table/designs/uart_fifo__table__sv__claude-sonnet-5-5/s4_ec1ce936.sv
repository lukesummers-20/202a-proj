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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    logic       tx_busy;
    logic [9:0] tx_sr;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;

    logic tx_start;
    assign tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = tx_busy ? tx_sr[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_sr   <= 10'h3FF;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_wr_i && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_start)
                tx_cnt <= tx_cnt - 3'd1;

            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_sr   <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_rp   <= tx_rp + 2'd1;
                tx_tick <= 6'd0;
                tx_bit  <= 4'd0;
            end else if (tx_busy) begin
                if (tx_tick == 6'd63) begin
                    tx_tick <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_sr  <= {1'b1, tx_sr[9:1]};
                        tx_bit <= tx_bit + 4'd1;
                    end
                end else begin
                    tx_tick <= tx_tick + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t rx_state;

    logic rx_s1, rx_s2;
    logic [5:0] rx_tick;
    logic [2:0] rx_bit;
    logic [7:0] rx_sr;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    logic rx_wr;
    assign rx_wr = (rx_state == RX_STOP) && (rx_tick == 6'd63) && (rx_cnt != 3'd4);

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_state <= RX_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 3'd0;
            rx_sr    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            case (rx_state)
                RX_IDLE: begin
                    rx_tick <= 6'd0;
                    rx_bit  <= 3'd0;
                    if (!rx_s2) rx_state <= RX_START;
                end
                RX_START: begin
                    if (rx_tick == 6'd31) begin
                        rx_tick <= 6'd0;
                        if (rx_s2) rx_state <= RX_IDLE;
                        else       rx_state <= RX_DATA;
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_tick == 6'd63) begin
                        rx_tick <= 6'd0;
                        rx_sr   <= {rx_s2, rx_sr[7:1]};
                        rx_bit  <= rx_bit + 3'd1;
                        if (rx_bit == 3'd7) rx_state <= RX_STOP;
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_tick == 6'd63) begin
                        rx_tick  <= 6'd0;
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            if (rx_wr) begin
                rx_mem[rx_wp] <= rx_sr;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_rd_i) rx_rp <= rx_rp + 2'd1;

            if (rx_wr && !rx_rd_i)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_wr && rx_rd_i)
                rx_cnt <= rx_cnt - 3'd1;
        end
    end

endmodule
