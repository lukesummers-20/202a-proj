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
    // Types
    // ------------------------------------------------------------
    typedef enum logic [0:0] { TX_IDLE, TX_BUSY } tx_state_t;
    typedef enum logic [0:0] { RX_IDLE, RX_BUSY } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                 // 0..4
    tx_state_t  tx_state;
    logic [5:0] tx_bit_timer;          // 0..63
    logic [3:0] tx_bit_idx;           // 0..9
    logic [9:0] tx_shift_reg;         // LSB first: start, data[0],...,data[7], stop

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                // 0..4
    rx_state_t  rx_state;
    logic [5:0] rx_baud_cnt;          // modulo 64 counter
    logic [3:0] rx_bit_cnt;           // 0..9
    logic [7:0] rx_shift_reg;         // assembling incoming byte

    // ------------------------------------------------------------
    // Synchronizer for rxd_i
    // ------------------------------------------------------------
    logic rxd_sync0, rxd_sync1;

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr    <= 2'd0;
            tx_rd_ptr    <= 2'd0;
            tx_cnt       <= 3'd0;
            tx_state     <= TX_IDLE;
            tx_bit_timer <= 6'd0;
            tx_bit_idx   <= 4'd0;
            tx_shift_reg <= 10'd0;
        end else begin
            // write side
            if (tx_wr_i && tx_cnt < 4) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end

            // transmit state machine
            case (tx_state)
                TX_IDLE: begin
                    if (cts_i == 1'b0 && tx_cnt > 0) begin
                        // start a new frame
                        tx_shift_reg <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0};
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;
                        tx_state     <= TX_BUSY;
                        tx_bit_timer <= 6'd0;
                        tx_bit_idx   <= 4'd0;
                    end
                end
                TX_BUSY: begin
                    if (tx_bit_timer == 6'd63) begin
                        tx_bit_timer <= 6'd0;
                        // shift to next bit (LSB first)
                        tx_shift_reg <= {1'b0, tx_shift_reg[9:1]};
                        tx_bit_idx   <= tx_bit_idx + 4'd1;
                        // after stop bit (bit index 9) finish frame
                        if (tx_bit_idx == 4'd9) begin
                            tx_state <= TX_IDLE;
                        end
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = (tx_state == TX_BUSY) ? tx_shift_reg[0] : 1'b1;

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // synchronizer reset
            rxd_sync0   <= 1'b1;
            rxd_sync1   <= 1'b1;
            // receiver state
            rx_state    <= RX_IDLE;
            rx_baud_cnt <= 6'd0;
            rx_bit_cnt  <= 4'd0;
            rx_shift_reg<= 8'd0;
            // FIFO reset
            rx_wr_ptr   <= 2'd0;
            rx_rd_ptr   <= 2'd0;
            rx_cnt      <= 3'd0;
        end else begin
            // ----------------------------------------------------------------
            // Input synchronizer
            // ----------------------------------------------------------------
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;

            // ----------------------------------------------------------------
            // Receiver state machine
            // ----------------------------------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    // detect falling edge after synchronization
                    if (rxd_sync1 && !rxd_sync0) begin
                        rx_state    <= RX_BUSY;
                        rx_baud_cnt <= 6'd0;
                        rx_bit_cnt  <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    if (rx_baud_cnt == 6'd31) begin
                        // sample middle of the current bit
                        if (rx_bit_cnt == 0) begin
                            // start bit, ignore
                        end else if (rx_bit_cnt <= 8) begin
                            rx_shift_reg[rx_bit_cnt-1] <= rxd_sync1;
                        end else if (rx_bit_cnt == 9) begin
                            // stop bit sampled – byte complete
                            if (rx_cnt < 4) begin
                                rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr <= rx_wr_ptr + 2'd1;
                                rx_cnt    <= rx_cnt + 3'd1;
                            end
                            // return to idle after stop bit
                            rx_state <= RX_IDLE;
                        end
                        rx_bit_cnt <= rx_bit_cnt + 4'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ----------------------------------------------------------------
            // Read side (host removes oldest byte)
            // ----------------------------------------------------------------
            if (rx_rd_i && rx_cnt > 0) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = (rx_cnt > 0) ? rx_fifo_mem[rx_rd_ptr] : 8'bx;

endmodule
