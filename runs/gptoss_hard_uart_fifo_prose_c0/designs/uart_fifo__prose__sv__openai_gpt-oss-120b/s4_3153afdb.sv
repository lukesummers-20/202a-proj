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
    // ------------------------------------------------------------
    // Transmit FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;               // 0..4

    // Transmit state machine
    typedef enum logic [1:0] {TX_IDLE, TX_SEND} tx_state_t;
    tx_state_t tx_state, tx_state_next;

    logic [9:0] tx_shift_reg;         // {stop, data[7:0], start}
    logic [3:0] tx_bit_cnt;           // 0..9
    logic [5:0] tx_clk_cnt;           // 0..63

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;               // 0..4

    // Receive synchronizer for async input
    logic rxd_sync0, rxd_sync1;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync0 <= 1'b1;
            rxd_sync1 <= 1'b1;
        end else begin
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;
        end
    end

    // Receive state machine
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t rx_state, rx_state_next;

    logic [5:0] rx_clk_cnt;           // 0..63 for baud timing
    logic [2:0] rx_bit_cnt;           // 0..7 data bits
    logic [7:0] rx_byte;             // current byte being assembled

    // ------------------------------------------------------------
    // TX logic
    // ------------------------------------------------------------
    // default outputs
    assign txd_o = (tx_state == TX_SEND) ? tx_shift_reg[0] : 1'b1;
    assign tx_full_o = (tx_cnt == 3'd4);

    // TX sequential logic
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO pointers and count
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
            // State
            tx_state  <= TX_IDLE;
            tx_shift_reg <= 10'd0;
            tx_bit_cnt   <= 4'd0;
            tx_clk_cnt   <= 6'd0;
        end else begin
            // ------- start a new frame if possible -------
            if (tx_state == TX_IDLE && tx_cnt != 0 && cts_i == 1'b0) begin
                // load shift register with start(0), data LSB first, stop(1)
                tx_shift_reg <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0};
                tx_bit_cnt   <= 4'd0;
                tx_clk_cnt   <= 6'd0;
                tx_state     <= TX_SEND;
                // pop FIFO
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
                tx_cnt    <= tx_cnt - 3'd1;
            end else if (tx_state == TX_SEND) begin
                // bit timing
                if (tx_clk_cnt == 6'd63) begin
                    tx_clk_cnt <= 6'd0;
                    if (tx_bit_cnt == 4'd9) begin
                        // last bit (stop) finished
                        tx_state <= TX_IDLE;
                    end else begin
                        // shift right; new MSB is zero
                        tx_shift_reg <= {1'b0, tx_shift_reg[9:1]};
                        tx_bit_cnt   <= tx_bit_cnt + 4'd1;
                    end
                end else begin
                    tx_clk_cnt <= tx_clk_cnt + 6'd1;
                end
            end

            // ------- write side of Tx FIFO -------
            if (tx_wr_i) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // RX logic
    // ------------------------------------------------------------
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];

    // RX sequential logic
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO pointers and count
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
            // State
            rx_state   <= RX_IDLE;
            rx_clk_cnt <= 6'd0;
            rx_bit_cnt <= 3'd0;
            rx_byte    <= 8'd0;
        end else begin
            // ------- state machine -------
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_sync1) begin
                        // detected low level -> possible start bit
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // sample start bit
                        if (!rxd_sync1) begin
                            // valid start, move to data bits
                            rx_state   <= RX_DATA;
                            rx_clk_cnt <= 6'd0;
                            rx_bit_cnt <= 3'd0;
                        end else begin
                            // false start, go back idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // sample data bit (LSB first)
                        rx_byte[rx_bit_cnt] <= rxd_sync1;
                        if (rx_bit_cnt == 3'd7) begin
                            // all data bits received, go to stop
                            rx_state   <= RX_STOP;
                        end else begin
                            rx_bit_cnt <= rx_bit_cnt + 3'd1;
                        end
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // stop bit sampled (ignored, could be 0)
                        // write byte to FIFO if not full
                        if (rx_cnt != 3'd4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_byte;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // back to idle for next frame
                        rx_state   <= RX_IDLE;
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ------- host read side -------
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end
endmodule
