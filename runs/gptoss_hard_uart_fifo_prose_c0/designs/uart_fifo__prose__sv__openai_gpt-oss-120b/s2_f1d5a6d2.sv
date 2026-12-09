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
    // Parameters
    // ------------------------------------------------------------
    localparam int BIT_TICKS = 64;          // cycles per UART bit
    localparam int FIFO_DEPTH = 4;
    localparam int PTR_W = 2;               // 2 bits for depth 4

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]               tx_fifo_mem [FIFO_DEPTH];
    logic [PTR_W-1:0]         tx_wr_ptr;
    logic [PTR_W-1:0]         tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= '0;
        end else if (tx_wr_i && !tx_full_o) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 1'b1;
            tx_cnt    <= tx_cnt + 1'b1;
        end
    end

    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_ACTIVE
    } tx_state_t;

    tx_state_t                 tx_state;
    logic [7:0]                tx_shift_reg;
    logic [3:0]                tx_bit_idx;   // 0=start,1..8=data,9=stop
    logic [5:0]                tx_bit_cnt;   // 0..63

    // default output
    assign txd_o = (tx_state == TX_IDLE) ? 1'b1 :
                  (tx_bit_idx == 0)               ? 1'b0 :               // start bit
                  (tx_bit_idx >= 1 && tx_bit_idx <= 8) ? tx_shift_reg[tx_bit_idx-1] :
                  1'b1;                                            // stop bit

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_rd_ptr     <= '0;
            tx_cnt        <= '0;
            tx_shift_reg  <= '0;
            tx_bit_idx    <= 4'd0;
            tx_bit_cnt    <= '0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    // Ready to start a new frame?
                    if (!cts_i && (tx_cnt != 0)) begin
                        // Pop a byte from FIFO
                        tx_shift_reg  <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr     <= tx_rd_ptr + 1'b1;
                        tx_cnt        <= tx_cnt - 1'b1;

                        tx_bit_idx    <= 4'd0;   // start bit
                        tx_bit_cnt    <= 6'd0;
                        tx_state      <= TX_ACTIVE;
                    end
                end
                TX_ACTIVE: begin
                    if (tx_bit_cnt == BIT_TICKS-1) begin
                        // End of current bit
                        tx_bit_cnt <= 6'd0;
                        tx_bit_idx <= tx_bit_idx + 1'b1;
                        if (tx_bit_idx == 4'd9) begin
                            // Completed stop bit -> return idle
                            tx_state <= TX_IDLE;
                        end
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]               rx_fifo_mem [FIFO_DEPTH];
    logic [PTR_W-1:0]         rx_wr_ptr;
    logic [PTR_W-1:0]         rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o       = (rx_cnt == FIFO_DEPTH);
    assign rx_data_o   = rx_fifo_mem[rx_rd_ptr];

    // Pop side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_cnt    <= '0;
        end else if (rx_rd_i && (rx_cnt != 0)) begin
            rx_rd_ptr <= rx_rd_ptr + 1'b1;
            rx_cnt    <= rx_cnt - 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Receiver synchronizer and edge detector
    // ------------------------------------------------------------
    logic rxd_sync0, rxd_sync1, rxd_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync0 <= 1'b1;
            rxd_sync1 <= 1'b1;
            rxd_prev  <= 1'b1;
        end else begin
            rxd_prev  <= rxd_sync1;
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;
        end
    end

    // Detect falling edge (start bit)
    wire start_edge = (rxd_prev == 1'b1) && (rxd_sync1 == 1'b0);

    // ------------------------------------------------------------
    // Receiver state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START_WAIT,   // wait half bit, confirm start
        RX_DATA,         // receive 8 data bits
        RX_STOP          // receive stop bit
    } rx_state_t;

    rx_state_t                rx_state;
    logic [5:0]               rx_bit_cnt;   // 0..63 within a bit
    logic [2:0]               rx_bit_index; // 0..7 data bits
    logic [7:0]               rx_shift_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_bit_cnt    <= '0;
            rx_bit_index  <= '0;
            rx_shift_reg  <= '0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        // start waiting half bit to sample middle of start bit
                        rx_bit_cnt <= 6'd0;
                        rx_state   <= RX_START_WAIT;
                    end
                end
                RX_START_WAIT: begin
                    if (rx_bit_cnt == (BIT_TICKS/2)-1) begin
                        // Sample start bit; it should be 0, otherwise abort
                        if (rxd_sync1 == 1'b0) begin
                            // proceed to data bits
                            rx_bit_cnt   <= 6'd0;
                            rx_bit_index <= 3'd0;
                            rx_state     <= RX_DATA;
                        end else begin
                            // false start, go back idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_bit_cnt == BIT_TICKS-1) begin
                        rx_bit_cnt <= 6'd0;
                        // sample data bit in the middle of the bit period
                        // (we sample at the next cycle after counter wraps,
                        // which corresponds to the middle given our timing)
                        rx_shift_reg[rx_bit_index] <= rxd_sync1;
                        if (rx_bit_index == 3'd7) begin
                            // all data bits received, move to stop
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_index <= rx_bit_index + 1'b1;
                        end
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_bit_cnt == (BIT_TICKS/2)-1) begin
                        // Sample stop bit (mid bit). Stop bit must be 1 per spec,
                        // but behaviour for 0 is unspecified, so we ignore.
                        // Push received byte into FIFO if not full
                        if (rx_cnt != FIFO_DEPTH) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr               <= rx_wr_ptr + 1'b1;
                            rx_cnt                  <= rx_cnt + 1'b1;
                        end
                        // Return to idle, ready for next start
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
