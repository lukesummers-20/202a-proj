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
    // ============================================================
    // Transmit FIFO (4‑byte)
    // ============================================================
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                     // 0‑4

    assign tx_full_o = (tx_cnt == 3'd4);

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else if (tx_wr_i && !tx_full_o) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 2'd1;
            tx_cnt    <= tx_cnt + 3'd1;
        end
    end

    // ============================================================
    // Transmit state machine
    // ============================================================
    typedef enum logic [1:0] {TX_IDLE, TX_ACTIVE} tx_state_t;
    tx_state_t    tx_state, tx_state_nxt;

    logic [9:0]   tx_shift_reg;
    logic [3:0]   tx_bit_idx;               // 0‑9
    logic [5:0]   tx_bit_timer;             // 0‑63

    // CTS handling with 4‑cycle grace after rising edge
    logic         cts_i_prev;
    logic         cts_grace_active;
    logic [1:0]   cts_grace_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            cts_i_prev        <= 1'b1;
            cts_grace_active  <= 1'b0;
            cts_grace_cnt     <= 2'd0;
        end else begin
            cts_i_prev <= cts_i;
            // detect rising edge (0→1)
            if (!cts_i_prev && cts_i) begin
                cts_grace_active <= 1'b1;
                cts_grace_cnt    <= 2'd0;
            end else if (cts_grace_active) begin
                if (cts_grace_cnt == 2'd3) begin
                    cts_grace_active <= 1'b0;
                end else begin
                    cts_grace_cnt <= cts_grace_cnt + 2'd1;
                end
            end
        end
    end

    // start condition
    logic start_allowed;
    assign start_allowed = (!cts_i) || cts_grace_active;

    // TX state transition
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_shift_reg <= 10'd0;
            tx_bit_idx   <= 4'd0;
            tx_bit_timer <= 6'd0;
            tx_rd_ptr    <= 2'd0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    if (tx_cnt != 3'd0 && start_allowed) begin
                        // pop FIFO entry
                        tx_shift_reg <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0};
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;
                        // start transmission
                        tx_state    <= TX_ACTIVE;
                        tx_bit_idx <= 4'd0;
                        tx_bit_timer <= 6'd0;
                    end
                end
                TX_ACTIVE: begin
                    if (tx_bit_timer == 6'd63) begin
                        tx_bit_timer <= 6'd0;
                        if (tx_bit_idx == 4'd9) begin
                            // last bit (stop) finished
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 4'd1;
                        end
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // TX output
    always_comb begin
        if (tx_state == TX_ACTIVE) begin
            txd_o = tx_shift_reg[tx_bit_idx];
        end else begin
            txd_o = 1'b1; // idle high
        end
    end

    // ============================================================
    // Receive FIFO (4‑byte)
    // ============================================================
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                     // 0‑4

    assign rx_empty_o = (rx_cnt == 3'd0);
    // rts_o may be delayed up to 4 cycles – a direct assignment is acceptable
    assign rts_o      = (rx_cnt == 3'd4);

    // read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else if (rx_rd_i && !rx_empty_o) begin
            rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_cnt    <= rx_cnt - 3'd1;
        end
    end

    // data output (oldest byte)
    always_comb begin
        if (!rx_empty_o) begin
            rx_data_o = rx_fifo_mem[rx_rd_ptr];
        end else begin
            rx_data_o = 8'd0; // unspecified, drive zero
        end
    end

    // ============================================================
    // Receive state machine
    // ============================================================
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t   rx_state, rx_state_nxt;

    logic [5:0]   rx_bit_timer;   // counts 0‑63 within a bit
    logic [2:0]   rx_bit_idx;     // 0‑7 data bits
    logic [7:0]   rx_shift_reg;
    logic         rxd_i_prev;

    // Edge detection for start bit
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_i_prev <= 1'b1;
        end else begin
            rxd_i_prev <= rxd_i;
        end
    end

    // Main RX FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_bit_timer  <= 6'd0;
            rx_bit_idx    <= 3'd0;
            rx_shift_reg  <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    // look for falling edge (idle high -> start low)
                    if (rxd_i_prev && !rxd_i) begin
                        rx_state      <= RX_START;
                        rx_bit_timer  <= 6'd0;
                    end
                end
                RX_START: begin
                    // wait half bit (31 cycles) then sample start bit
                    if (rx_bit_timer == 6'd31) begin
                        // verify start bit is still low
                        if (!rxd_i) begin
                            // good start, move to data bits
                            rx_state     <= RX_DATA;
                            rx_bit_idx   <= 3'd0;
                            rx_shift_reg <= 8'd0;
                            rx_bit_timer <= 6'd0;
                        end else begin
                            // false start, go back to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer + 6'd1;
                    end
                end
                RX_DATA: begin
                    // count full bit periods; sample at end of each 64‑cycle window
                    if (rx_bit_timer == 6'd63) begin
                        // sample data bit (LSB first)
                        rx_shift_reg[rx_bit_idx] <= rxd_i;
                        if (rx_bit_idx == 3'd7) begin
                            // all data bits received, go to stop bit
                            rx_state     <= RX_STOP;
                            rx_bit_timer <= 6'd0;
                        end else begin
                            rx_bit_idx   <= rx_bit_idx + 3'd1;
                            rx_bit_timer <= 6'd0;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer + 6'd1;
                    end
                end
                RX_STOP: begin
                    // wait 64 cycles for stop bit, then store byte
                    if (rx_bit_timer == 6'd63) begin
                        // stop bit sampling (ignored per spec)
                        // store received byte if FIFO not full
                        if (rx_cnt != 3'd4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // back to idle, ready for next frame
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_bit_timer <= rx_bit_timer + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
