/* verilator lint_off BLKANDNBLK */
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
    //  Transmit FIFO (4‑byte)
    // ------------------------------------------------------------
    localparam int TX_FIFO_DEPTH = 4;
    logic [7:0] tx_fifo [0:TX_FIFO_DEPTH-1];
    logic [1:0] tx_head;               // points to next byte to transmit
    logic [1:0] tx_tail;               // points to next write position
    logic [2:0] tx_cnt;                // number of bytes in FIFO (0‑4)

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_head <= 2'd0;
            tx_tail <= 2'd0;
            tx_cnt  <= 3'd0;
        end else begin
            if (tx_wr_i) begin
                tx_fifo[tx_tail] <= tx_data_i;
                tx_tail <= tx_tail + 2'd1;
                tx_cnt  <= tx_cnt + 3'd1;
            end
            // removal from FIFO is performed by TX state machine
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    //  Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE = 2'd0,
        TX_BUSY = 2'd1
    } tx_state_t;

    tx_state_t   tx_state;
    logic [9:0]  tx_shift;      // {stop, data[7:0], start}
    logic [3:0]  tx_bit_cnt;   // 0‑9
    logic [5:0]  tx_clk_cnt;   // 0‑63

    // default output
    assign txd_o = (tx_state == TX_BUSY) ? tx_shift[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state    <= TX_IDLE;
            tx_shift    <= 10'd0;
            tx_bit_cnt  <= 4'd0;
            tx_clk_cnt  <= 6'd0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    // start a new frame if allowed
                    if (!cts_i && (tx_cnt != 3'd0)) begin
                        // load shift register with start, data, stop
                        tx_shift   <= {1'b1, tx_fifo[tx_head], 1'b0};
                        tx_bit_cnt <= 4'd0;
                        tx_clk_cnt <= 6'd63;          // first bit will be held 64 cycles
                        // remove from FIFO at start of frame
                        tx_head    <= tx_head + 2'd1;
                        tx_cnt     <= tx_cnt - 3'd1;
                        tx_state   <= TX_BUSY;
                    end
                end
                TX_BUSY: begin
                    if (tx_clk_cnt != 6'd0) begin
                        tx_clk_cnt <= tx_clk_cnt - 6'd1;
                    end else begin
                        // time to advance to next bit
                        tx_shift   <= {1'b0, tx_shift[9:1]}; // shift right
                        tx_bit_cnt <= tx_bit_cnt + 4'd1;
                        tx_clk_cnt <= 6'd63;
                        if (tx_bit_cnt == 4'd9) begin
                            // stop bit just transmitted, go idle next cycle
                            tx_state <= TX_IDLE;
                        end
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    //  Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    localparam int RX_FIFO_DEPTH = 4;
    logic [7:0] rx_fifo [0:RX_FIFO_DEPTH-1];
    logic [1:0] rx_head;               // points to oldest byte
    logic [1:0] rx_tail;               // points to next write position
    logic [2:0] rx_cnt;                // 0‑4

    // read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_head <= 2'd0;
            rx_tail <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            if (rx_rd_i && rx_cnt != 3'd0) begin
                rx_head <= rx_head + 2'd1;
                rx_cnt  <= rx_cnt - 3'd1;
            end
        end
    end

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_empty_o ? 8'hxx : rx_fifo[rx_head];
    assign rts_o      = (rx_cnt == 3'd4);   // allowed delay up to 4 cycles

    // ------------------------------------------------------------
    //  Receive synchronizer and edge detector
    // ------------------------------------------------------------
    logic rxd_sync_0, rxd_sync_1;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
        end
    end
    logic rxd_sync; assign rxd_sync = rxd_sync_1;

    logic rxd_prev;
    always_ff @(posedge clk) begin
        if (rst)
            rxd_prev <= 1'b1;
        else
            rxd_prev <= rxd_sync;
    end
    wire start_edge = (rxd_prev == 1'b1) && (rxd_sync == 1'b0);

    // ------------------------------------------------------------
    //  Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE = 2'd0,
        RX_BUSY = 2'd1
    } rx_state_t;

    rx_state_t   rx_state;
    logic [2:0]  rx_bit_cnt;   // 0‑7 data bits, 8 = stop bit
    logic [5:0]  rx_clk_cnt;    // 0‑63
    logic [7:0]  rx_shift;      // received data bits LSB first

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_bit_cnt  <= 3'd0;
            rx_clk_cnt  <= 6'd0;
            rx_shift    <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        // start bit detected, begin sampling after one bit period
                        rx_state    <= RX_BUSY;
                        rx_bit_cnt  <= 3'd0;
                        rx_clk_cnt  <= 6'd63;   // wait a full bit period before first data bit
                    end
                end
                RX_BUSY: begin
                    if (rx_clk_cnt != 6'd0) begin
                        rx_clk_cnt <= rx_clk_cnt - 6'd1;
                    end else begin
                        // time to sample a bit
                        if (rx_bit_cnt < 3'd8) begin
                            // data bits
                            rx_shift[rx_bit_cnt] <= rxd_sync;
                            rx_bit_cnt <= rx_bit_cnt + 3'd1;
                            rx_clk_cnt <= 6'd63;
                        end else begin
                            // stop bit (ignored)
                            // store byte if FIFO not full
                            if (rx_cnt != 3'd4) begin
                                rx_fifo[rx_tail] <= rx_shift;
                                rx_tail <= rx_tail + 2'd1;
                                rx_cnt  <= rx_cnt + 3'd1;
                            end
                            // return to idle
                            rx_state   <= RX_IDLE;
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end
endmodule
