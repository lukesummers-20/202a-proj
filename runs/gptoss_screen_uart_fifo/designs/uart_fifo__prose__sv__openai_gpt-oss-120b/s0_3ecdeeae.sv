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
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_ACTIVE
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;               // 0..4
    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Transmit State Machine
    // ------------------------------------------------------------
    tx_state_t  tx_state;
    logic [9:0] tx_shift_reg;         // {stop, data[7:0], start}
    logic [3:0] tx_bit_cnt;           // 0..9
    logic [5:0] tx_clk_cnt;           // 0..63

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;               // 0..4
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];

    // ------------------------------------------------------------
    // Receive State Machine
    // ------------------------------------------------------------
    rx_state_t  rx_state;
    logic [5:0] rx_clk_cnt;          // 0..63
    logic [2:0] rx_bit_idx;          // 0..7
    logic [7:0] rx_shift_reg;        // received data bits
    logic       rxd_sync, rxd_sync_d; // simple synchroniser + edge detect

    // ------------------------------------------------------------
    // Synchronise rxd_i (avoid metastability)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync   <= 1'b1;
            rxd_sync_d <= 1'b1;
        end else begin
            rxd_sync_d <= rxd_sync;
            rxd_sync   <= rxd_i;
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO write logic
    // ------------------------------------------------------------
    logic tx_write;
    assign tx_write = tx_wr_i && !tx_full_o;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_write) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end
            // Dequeue happens in transmit state machine (see below)
        end
    end

    // ------------------------------------------------------------
    // Transmit State Machine
    // ------------------------------------------------------------
    logic start_tx; // condition to start a new frame
    assign start_tx = (tx_state == TX_IDLE) && (tx_cnt != 3'd0) && (cts_i == 1'b0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_shift_reg  <= 10'd0;
            tx_bit_cnt    <= 4'd0;
            tx_clk_cnt    <= 6'd0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;               // idle line high
                    if (start_tx) begin
                        // Load shift register: {stop, data[7:0], start}
                        tx_shift_reg <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0};
                        tx_bit_cnt   <= 4'd0;
                        tx_clk_cnt   <= 6'd0;
                        tx_state     <= TX_ACTIVE;
                        // Dequeue byte
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;
                    end
                end
                TX_ACTIVE: begin
                    txd_o <= tx_shift_reg[0];
                    if (tx_clk_cnt == 6'd63) begin
                        // advance to next bit
                        tx_shift_reg <= {1'b0, tx_shift_reg[9:1]};
                        tx_clk_cnt   <= 6'd0;
                        tx_bit_cnt   <= tx_bit_cnt + 4'd1;
                        if (tx_bit_cnt == 4'd9) begin
                            // last bit (stop) just transmitted
                            tx_state <= TX_IDLE;
                        end
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO write (push) logic (handled in receiver)
    // ------------------------------------------------------------
    // ------------------------------------------------------------
    // Receive State Machine
    // ------------------------------------------------------------
    logic start_bit_detect;
    assign start_bit_detect = (rxd_sync_d == 1'b1) && (rxd_sync == 1'b0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_clk_cnt  <= 6'd0;
            rx_bit_idx  <= 3'd0;
            rx_shift_reg<= 8'd0;
            rx_wr_ptr   <= 2'd0;
            rx_cnt      <= 3'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_bit_detect) begin
                        // Detected falling edge -> possible start bit
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd31) begin
                        // Sample start bit in middle of bit period
                        if (rxd_sync == 1'b0) begin
                            // Valid start, move to data bits
                            rx_state   <= RX_DATA;
                            rx_bit_idx <= 3'd0;
                            rx_shift_reg <= 8'd0;
                        end else begin
                            // False start, return to idle
                            rx_state <= RX_IDLE;
                        end
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // Sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync;
                        rx_bit_idx <= rx_bit_idx + 3'd1;
                        rx_clk_cnt <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            // All 8 bits received, move to stop bit
                            rx_state <= RX_STOP;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // Sample stop bit (ignored, may be 0/1)
                        // Push received byte into FIFO if space
                        if (rx_cnt != 3'd4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // Return to idle, ready for next frame
                        rx_state   <= RX_IDLE;
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // Host read from receive FIFO
            if (rx_rd_i && (rx_cnt != 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // RTS output (may be delayed up to 4 cycles – simple combinatorial)
    // ------------------------------------------------------------
    assign rts_o = (rx_cnt == 3'd4);
endmodule
