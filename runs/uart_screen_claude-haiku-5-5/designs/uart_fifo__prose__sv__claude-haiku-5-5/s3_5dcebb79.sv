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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    state_t     tx_state;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [9:0] tx_frame;
    logic       tx_push;
    logic       tx_pop;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop    = (tx_state == S_IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= S_IDLE;
            tx_tick  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_frame <= 10'h3FF;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end

            if (tx_push && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (tx_pop && !tx_push)
                tx_cnt <= tx_cnt - 3'd1;

            case (tx_state)
                S_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_state <= S_BUSY;
                        tx_frame <= {1'b1, tx_mem[tx_rp], 1'b0};
                        tx_rp    <= tx_rp + 2'd1;
                        txd_o    <= 1'b0;
                        tx_tick  <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                S_BUSY: begin
                    if (tx_tick == 6'd63) begin
                        tx_tick <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_state <= S_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            txd_o  <= tx_frame[tx_bit + 4'd1];
                        end
                    end else begin
                        tx_tick <= tx_tick + 6'd1;
                    end
                end
                default: begin
                    tx_state <= S_IDLE;
                    txd_o    <= 1'b1;
                end
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    state_t     rx_state;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_sample;
    logic       rx_push;
    logic       rx_pop;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    assign rx_sample = (rx_state == S_BUSY) && (rx_tick == 6'd31);
    assign rx_push   = rx_sample && (rx_bit == 4'd9) && rxd_i && (rx_cnt != 3'd4);
    assign rx_pop    = rx_rd_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_state <= S_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (rx_pop && !rx_push)
                rx_cnt <= rx_cnt - 3'd1;

            case (rx_state)
                S_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= S_BUSY;
                        rx_tick  <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                S_BUSY: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_sample) begin
                        rx_bit <= rx_bit + 4'd1;
                        if (rx_bit == 4'd0) begin
                            if (rxd_i)
                                rx_state <= S_IDLE;   // not a valid start bit
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh <= {rxd_i, rx_sh[7:1]};
                        end else begin
                            rx_state <= S_IDLE;       // stop bit sampled
                        end
                    end
                end
                default: rx_state <= S_IDLE;
            endcase
        end
    end

endmodule
