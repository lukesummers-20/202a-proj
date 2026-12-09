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
    // Types
    // ============================================================
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // ============================================================
    // Parameters
    // ============================================================
    localparam FIFO_DEPTH = 4;
    localparam PTR_W      = $clog2(FIFO_DEPTH);

    // ============================================================
    // Transmit FIFO
    // ============================================================
    logic [7:0]               tx_fifo   [FIFO_DEPTH-1:0];
    logic [PTR_W-1:0]         tx_head, tx_tail;
    logic [2:0]               tx_cnt;               // 0..4

    // ============================================================
    // Transmit logic
    // ============================================================
    logic                     tx_busy;              // frame in progress
    logic [9:0]               tx_shift_reg;         // LSB = current output
    logic [5:0]               tx_baud_cnt;          // 0..63
    logic [3:0]               tx_bit_cnt;           // bits remaining after current

    // Transmit output
    assign txd_o = tx_busy ? tx_shift_reg[0] : 1'b1;

    // ============================================================
    // Receive synchronizer
    // ============================================================
    logic rxd_sync_0, rxd_sync_1, rxd_sync;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
        end
    end
    assign rxd_sync = rxd_sync_1;

    // ============================================================
    // Receive FIFO
    // ============================================================
    logic [7:0]               rx_fifo   [FIFO_DEPTH-1:0];
    logic [PTR_W-1:0]         rx_head, rx_tail;
    logic [2:0]               rx_cnt;               // 0..4

    // ============================================================
    // Receive logic
    // ============================================================
    rx_state_t                rx_state;
    logic [5:0]                rx_baud_cnt;          // 0..63
    logic [2:0]                rx_bit_idx;           // 0..7
    logic [7:0]               rx_shift_reg;
    logic                     rxd_prev;

    // ============================================================
    // Output combinational assignments
    // ============================================================
    assign tx_full_o  = (tx_cnt == FIFO_DEPTH);
    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == FIFO_DEPTH);
    assign rx_data_o  = (rx_cnt != 0) ? rx_fifo[rx_head] : 8'hxx;

    // ============================================================
    // Transmit FIFO write logic
    // ============================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_head    <= '0;
            tx_tail    <= '0;
            tx_cnt     <= '0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo[tx_tail] <= tx_data_i;
                tx_tail <= tx_tail + 1'b1;
                tx_cnt  <= tx_cnt + 1'b1;
            end
        end
    end

    // ============================================================
    // Transmit state machine
    // ============================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy       <= 1'b0;
            tx_shift_reg  <= 10'b1111111111;
            tx_baud_cnt   <= 6'd0;
            tx_bit_cnt    <= 4'd0;
        end else begin
            // Frame progression
            if (tx_busy) begin
                if (tx_baud_cnt == 6'd63) begin
                    // advance to next bit
                    tx_shift_reg <= {1'b1, tx_shift_reg[9:1]};
                    tx_baud_cnt  <= 6'd0;
                    if (tx_bit_cnt == 4'd0) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt - 1'b1;
                    end
                end else begin
                    tx_baud_cnt <= tx_baud_cnt + 1'b1;
                end
            end else begin
                // Idle: start new frame if possible
                if (!cts_i && (tx_cnt != 0)) begin
                    // Pop FIFO entry
                    tx_shift_reg <= {1'b1, tx_fifo[tx_head], 1'b0};
                    tx_head      <= tx_head + 1'b1;
                    tx_cnt       <= tx_cnt - 1'b1;
                    // Initialise frame transmission
                    tx_busy      <= 1'b1;
                    tx_bit_cnt   <= 4'd9;          // 9 bits remain after start bit
                    tx_baud_cnt  <= 6'd0;
                end
            end
        end
    end

    // ============================================================
    // Receive state machine
    // ============================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_baud_cnt<= 6'd0;
            rx_bit_idx <= 3'd0;
            rx_shift_reg<= 8'd0;
            rxd_prev   <= 1'b1;
            rx_head    <= '0;
            rx_tail    <= '0;
            rx_cnt     <= '0;
        end else begin
            // Update previous sampled value for edge detection
            rxd_prev <= rxd_sync;

            // Host read (pop) handling
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_head <= rx_head + 1'b1;
                rx_cnt  <= rx_cnt - 1'b1;
            end

            // FSM
            case (rx_state)
                RX_IDLE: begin
                    // Detect falling edge (idle 1 -> start 0)
                    if (rxd_prev && !rxd_sync) begin
                        rx_state    <= RX_START;
                        rx_baud_cnt <= 6'd0;
                    end
                end

                RX_START: begin
                    // Wait half‑bit to sample middle of start bit
                    if (rx_baud_cnt == 6'd31) begin
                        // Verify still low
                        if (!rxd_sync) begin
                            rx_state    <= RX_DATA;
                            rx_baud_cnt <= 6'd0;
                            rx_bit_idx  <= 3'd0;
                            rx_shift_reg<= 8'd0;
                        end else begin
                            // False start, go back to idle
                            rx_state    <= RX_IDLE;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1'b1;
                    end
                end

                RX_DATA: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // Sample data bit (LSB first)
                        rx_shift_reg[rx_bit_idx] <= rxd_sync;
                        rx_baud_cnt <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state   <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1'b1;
                    end
                end

                RX_STOP: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // Stop bit sampled (ignore value)
                        // Store byte if FIFO not full
                        if (rx_cnt < FIFO_DEPTH) begin
                            rx_fifo[rx_tail] <= rx_shift_reg;
                            rx_tail <= rx_tail + 1'b1;
                            rx_cnt  <= rx_cnt + 1'b1;
                        end
                        // Return to idle for next frame
                        rx_state    <= RX_IDLE;
                        rx_baud_cnt <= 6'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1'b1;
                    end
                end

                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
