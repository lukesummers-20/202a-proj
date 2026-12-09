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
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    typedef enum logic [2:0] {
        RX_IDLE,
        RX_WAIT_HALF,
        RX_BIT
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (4 entries)
    // ------------------------------------------------------------
    localparam int TX_FIFO_DEPTH = 4;
    logic [7:0] tx_fifo_mem [TX_FIFO_DEPTH-1:0];
    logic [$clog2(TX_FIFO_DEPTH)-1:0] tx_wr_ptr;
    logic [$clog2(TX_FIFO_DEPTH)-1:0] tx_rd_ptr;
    logic [2:0]                        tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------
    localparam int RX_FIFO_DEPTH = 4;
    logic [7:0] rx_fifo_mem [RX_FIFO_DEPTH-1:0];
    logic [$clog2(RX_FIFO_DEPTH)-1:0] rx_wr_ptr;
    logic [$clog2(RX_FIFO_DEPTH)-1:0] rx_rd_ptr;
    logic [2:0]                       rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    tx_state_t   tx_state;
    logic [5:0]  tx_baud_cnt;   // 0..63
    logic [2:0]  tx_bit_idx;    // 0..7
    logic [7:0]  tx_shift_reg;  // current byte being transmitted

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    // Synchronizer for rxd_i
    logic [1:0] rxd_sync;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
        end else begin
            rxd_sync[0] <= rxd_i;
            rxd_sync[1] <= rxd_sync[0];
        end
    end

    // Edge detection: falling edge when line goes 1->0
    logic rxd_fall;
    assign rxd_fall = (rxd_sync[1] == 1'b1) && (rxd_sync[0] == 1'b0);

    rx_state_t   rx_state;
    logic [6:0]  rx_sample_cnt; // counts cycles until next sample (32 or 64)
    logic [3:0]  rx_bit_cnt;    // 0=start,1-8=data,9=stop
    logic [7:0]  rx_shift_reg;
    logic        rx_sample_tick;

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    // Main sequential block
    always_ff @(posedge clk) begin
        if (rst) begin
            // Reset TX FIFO
            tx_wr_ptr   <= '0;
            tx_rd_ptr   <= '0;
            tx_cnt      <= '0;
            // Reset TX state machine
            tx_state    <= TX_IDLE;
            tx_baud_cnt <= '0;
            tx_bit_idx  <= '0;
            tx_shift_reg<= '0;
            txd_o       <= 1'b1;

            // Reset RX FIFO
            rx_wr_ptr   <= '0;
            rx_rd_ptr   <= '0;
            rx_cnt      <= '0;
            // Reset RX state machine
            rx_state    <= RX_IDLE;
            rx_sample_cnt <= '0;
            rx_bit_cnt  <= '0;
            rx_shift_reg<= '0;

            // Reset status flags
            tx_full_o   <= 1'b0;
            rx_empty_o  <= 1'b1;
            rts_o       <= 1'b0;
        end else begin
            // -------------------------
            // Transmit FIFO write side
            // -------------------------
            if (tx_wr_i && (tx_cnt != TX_FIFO_DEPTH)) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end

            // -------------------------
            // Transmit state machine
            // -------------------------
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1; // idle line high
                    if ((tx_cnt != 0) && (cts_i == 1'b0)) begin
                        // Pop byte from FIFO
                        tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 1'b1;
                        tx_cnt       <= tx_cnt - 1'b1;
                        // Start start bit
                        tx_state     <= TX_START;
                        tx_baud_cnt  <= 6'd63;
                        txd_o        <= 1'b0; // start bit
                    end
                end
                TX_START: begin
                    if (tx_baud_cnt == 6'd0) begin
                        // Move to data bits
                        tx_state    <= TX_DATA;
                        tx_baud_cnt <= 6'd63;
                        tx_bit_idx  <= 3'd0;
                        txd_o       <= tx_shift_reg[0];
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt - 1'b1;
                    end
                end
                TX_DATA: begin
                    if (tx_baud_cnt == 6'd0) begin
                        if (tx_bit_idx == 3'd7) begin
                            // Last data bit done, move to stop
                            tx_state    <= TX_STOP;
                            tx_baud_cnt <= 6'd63;
                            txd_o       <= 1'b1; // stop bit (line high)
                        end else begin
                            // Next data bit
                            tx_bit_idx  <= tx_bit_idx + 1'b1;
                            tx_baud_cnt <= 6'd63;
                            txd_o       <= tx_shift_reg[tx_bit_idx + 1'b1];
                        end
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt - 1'b1;
                    end
                end
                TX_STOP: begin
                    if (tx_baud_cnt == 6'd0) begin
                        // Frame completed, go back to idle
                        tx_state <= TX_IDLE;
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt - 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase

            // -------------------------
            // Transmit FIFO status flag
            // -------------------------
            tx_full_o <= (tx_cnt == TX_FIFO_DEPTH);

            // -------------------------
            // Receive FIFO read side
            // -------------------------
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end

            // -------------------------
            // Receive state machine
            // -------------------------
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_fall) begin
                        // Detected start bit edge
                        rx_state       <= RX_WAIT_HALF;
                        rx_sample_cnt  <= 7'd31; // half bit (32 cycles total, count from 31 to 0)
                        rx_bit_cnt     <= 4'd0; // start bit counter
                    end
                end
                RX_WAIT_HALF: begin
                    if (rx_sample_cnt == 7'd0) begin
                        // Sample start bit (should be 0)
                        // Move to data bits
                        rx_state      <= RX_BIT;
                        rx_sample_cnt <= 7'd63; // full bit period for subsequent bits
                        rx_bit_cnt    <= 4'd1; // first data bit index 1
                    end else begin
                        rx_sample_cnt <= rx_sample_cnt - 1'b1;
                    end
                end
                RX_BIT: begin
                    if (rx_sample_cnt == 7'd0) begin
                        // Sample current bit
                        if (rx_bit_cnt <= 4'd8) begin
                            // Data bits (1..8)
                            if (rx_bit_cnt >= 4'd1 && rx_bit_cnt <= 4'd8) begin
                                rx_shift_reg[rx_bit_cnt-1] <= rxd_sync[0];
                            end
                            // Advance to next bit
                            rx_bit_cnt    <= rx_bit_cnt + 1'b1;
                            rx_sample_cnt <= 7'd63;
                        end else begin
                            // Stop bit (rx_bit_cnt == 9)
                            // Frame complete
                            // Store received byte if FIFO not full
                            if (rx_cnt != RX_FIFO_DEPTH) begin
                                rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr              <= rx_wr_ptr + 1'b1;
                                rx_cnt                 <= rx_cnt + 1'b1;
                            end
                            // Return to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_sample_cnt <= rx_sample_cnt - 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // -------------------------
            // Receive FIFO status flags
            // -------------------------
            rx_empty_o <= (rx_cnt == 0);
            rts_o      <= (rx_cnt == RX_FIFO_DEPTH);

            // -------------------------
            // Output the oldest received byte
            // -------------------------
            if (rx_cnt != 0) begin
                rx_data_o <= rx_fifo_mem[rx_rd_ptr];
            end else begin
                rx_data_o <= 8'h00; // value undefined when empty
            end
        end
    end

endmodule
