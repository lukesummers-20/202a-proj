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
    // Type definitions
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0]  tx_fifo   [0:3];
    logic [1:0]  tx_wr_ptr, tx_rd_ptr;
    logic [2:0]  tx_cnt;                 // 0‑4 entries
    logic        tx_full_reg;

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0]  rx_fifo   [0:3];
    logic [1:0]  rx_wr_ptr, rx_rd_ptr;
    logic [2:0]  rx_cnt;                 // 0‑4 entries
    logic        rts_reg;
    logic        rx_empty_reg;

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    logic            tx_active;          // frame in progress
    logic [9:0]      tx_shift_reg;       // {stop, data[7:0], start}
    logic [3:0]      tx_bit_idx;         // 0‑9
    logic [5:0]      tx_clk_cnt;         // 0‑63

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    logic [1:0]      rxd_sync;           // 2‑stage synchroniser
    rx_state_t       rx_state;
    logic [5:0]      rx_bit_timer;       // 0‑63
    logic [3:0]      rx_bit_idx;         // 0‑7 (data bits)
    logic [7:0]      rx_shift_reg;       // received byte (LSB first)

    // ------------------------------------------------------------
    // Synchronise rxd_i
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;       // idle high
        end else begin
            rxd_sync[1] <= rxd_sync[0];
            rxd_sync[0] <= rxd_i;
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO write, transmit state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO pointers / counters
            tx_wr_ptr   <= 2'd0;
            tx_rd_ptr   <= 2'd0;
            tx_cnt      <= 3'd0;
            tx_full_reg <= 1'b0;

            // Transmit state
            tx_active   <= 1'b0;
            tx_shift_reg<= 10'd0;
            tx_bit_idx  <= 4'd0;
            tx_clk_cnt  <= 6'd0;
        end else begin
            // ----- FIFO write -------------------------------------------------
            if (tx_wr_i && tx_cnt < 3'd4) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr           <= tx_wr_ptr + 2'd1;
                tx_cnt              <= tx_cnt + 3'd1;
            end

            // ----- Transmit state machine -------------------------------------
            if (tx_active) begin
                // count clock cycles for current bit
                if (tx_clk_cnt == 6'd63) begin
                    tx_clk_cnt <= 6'd0;
                    if (tx_bit_idx == 4'd9) begin
                        // stop bit just finished
                        tx_active <= 1'b0;
                    end else begin
                        // advance to next bit
                        tx_bit_idx   <= tx_bit_idx + 4'd1;
                        tx_shift_reg <= {1'b1, tx_shift_reg[9:1]};
                    end
                end else begin
                    tx_clk_cnt <= tx_clk_cnt + 6'd1;
                end
            end else begin
                // idle : possibly start a new frame
                if (cts_i == 1'b0 && tx_cnt > 3'd0) begin
                    // pop oldest byte from FIFO and start frame
                    tx_shift_reg <= {1'b1, tx_fifo[tx_rd_ptr], 1'b0}; // {stop, data, start}
                    tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                    tx_cnt       <= tx_cnt - 3'd1;
                    tx_active    <= 1'b1;
                    tx_bit_idx   <= 4'd0;
                    tx_clk_cnt   <= 6'd0;
                end
            end

            // ----- Update tx_full_o (one‑cycle delayed) ------------------------
            tx_full_reg <= (tx_cnt == 3'd4);
        end
    end

    assign txd_o     = tx_active ? tx_shift_reg[0] : 1'b1;
    assign tx_full_o = tx_full_reg;

    // ------------------------------------------------------------
    // Receive FIFO read, receive state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO pointers / counters
            rx_wr_ptr    <= 2'd0;
            rx_rd_ptr    <= 2'd0;
            rx_cnt       <= 3'd0;
            rts_reg      <= 1'b0;
            rx_empty_reg <= 1'b1;

            // Receive state
            rx_state       <= RX_IDLE;
            rx_bit_timer   <= 6'd0;
            rx_bit_idx     <= 4'd0;
            rx_shift_reg   <= 8'd0;
        end else begin
            // ----- FIFO read -------------------------------------------------
            if (rx_rd_i && rx_cnt > 3'd0) begin
                rx_rd_ptr    <= rx_rd_ptr + 2'd1;
                rx_cnt       <= rx_cnt - 3'd1;
            end

            // ----- Receive state machine -------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_sync[0] == 1'b0) begin
                        // detected start bit (line low)
                        rx_state     <= RX_START;
                        rx_bit_timer <= 6'd31; // half‑bit to sample start
                    end
                end
                RX_START: begin
                    if (rx_bit_timer == 6'd0) begin
                        // sample start (ignored), move to data bits
                        rx_state     <= RX_DATA;
                        rx_bit_idx   <= 4'd0;
                        rx_bit_timer <= 6'd63;
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_bit_timer == 6'd0) begin
                        // sample data bit LSB first
                        rx_shift_reg[rx_bit_idx] <= rxd_sync[0];
                        if (rx_bit_idx == 4'd7) begin
                            // last data bit collected, go to stop bit
                            rx_state     <= RX_STOP;
                            rx_bit_timer <= 6'd63;
                        end else begin
                            rx_bit_idx   <= rx_bit_idx + 4'd1;
                            rx_bit_timer <= 6'd63;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_bit_timer == 6'd0) begin
                        // sample stop bit (ignored) and store byte if space
                        if (rx_cnt < 3'd4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr           <= rx_wr_ptr + 2'd1;
                            rx_cnt              <= rx_cnt + 3'd1;
                        end
                        // after stop, look for next start immediately
                        if (rxd_sync[0] == 1'b0) begin
                            rx_state     <= RX_START;
                            rx_bit_timer <= 6'd31;
                        end else begin
                            rx_state     <= RX_IDLE;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ----- Update status signals (up to 4‑cycle latency allowed) ---
            rts_reg      <= (rx_cnt == 3'd4);
            rx_empty_reg <= (rx_cnt == 3'd0);
        end
    end

    assign rx_data_o   = rx_fifo[rx_rd_ptr];
    assign rx_empty_o  = rx_empty_reg;
    assign rts_o       = rts_reg;

endmodule
