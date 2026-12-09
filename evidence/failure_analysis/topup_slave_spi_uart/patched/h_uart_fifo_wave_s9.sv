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

    typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    tx_state_t tx_state;
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    rx_state_t rx_state;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic tx_start;
    logic tx_push;
    logic rx_push;
    logic rx_pop;

    assign tx_start   = (tx_state == TX_IDLE) && (tx_cnt != 3'd0) && !cts_i;
    assign tx_push    = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o  = (tx_cnt == 3'd4);

    assign rx_push    = (rx_state == RX_BUSY) && (rx_tick == 6'd31) && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_tick  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
            rx_state <= RX_IDLE;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            // ---------------- transmit FIFO write ----------------
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_push} - {2'b00, tx_start};

            // ---------------- transmitter ----------------
            case (tx_state)
                TX_IDLE: begin
                    if (tx_start) begin
                        tx_state <= TX_BUSY;
                        txd_o    <= 1'b0;
                        tx_sh    <= tx_mem[tx_rp];
                        tx_rp    <= tx_rp + 2'd1;
                        tx_tick  <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                TX_BUSY: begin
                    if (tx_tick == 6'd63) begin
                        tx_tick <= 6'd0;
                        tx_bit  <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8) begin
                            txd_o <= 1'b1;               // stop bit
                        end else if (tx_bit < 4'd8) begin
                            txd_o <= tx_sh[0];           // data bits LSB first
                            tx_sh <= {1'b1, tx_sh[7:1]};
                        end
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                        end
                    end else begin
                        tx_tick <= tx_tick + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase

            // ---------------- receive FIFO ----------------
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            // ---------------- receiver ----------------
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= RX_BUSY;
                        rx_tick  <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    if (rx_tick == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            if (rxd_i) rx_state <= RX_IDLE; // false start
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh <= {rxd_i, rx_sh[7:1]};
                        end
                    end
                    if (rx_tick == 6'd31 && rx_bit == 4'd9) rx_state <= RX_IDLE; if (rx_tick == 6'd63) begin
                        rx_tick <= 6'd0;
                        rx_bit  <= rx_bit + 4'd1;
                        if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
