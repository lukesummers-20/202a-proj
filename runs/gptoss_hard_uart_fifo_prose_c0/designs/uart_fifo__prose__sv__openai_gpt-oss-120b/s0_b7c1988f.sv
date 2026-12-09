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
    logic [2:0] tx_cnt; // 0..4

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
        end else if (tx_wr_i && !tx_full_o) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 2'd1;
        end
    end

    // read side is handled inside transmitter state machine

    assign tx_full_o = (tx_cnt == 3'd4);
    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_BUSY
    } tx_state_t;

    tx_state_t   tx_state;
    logic [5:0]  tx_clkcnt;      // 0..63
    logic [3:0]  tx_bitcnt;     // 0..9
    logic [9:0]  tx_shift;      // start + data[7:0] + stop

    // Transmit output default
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state   <= TX_IDLE;
            txd_o      <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    // start a new frame if FIFO not empty and CTS allows
                    if ((tx_cnt != 3'd0) && (cts_i == 1'b0)) begin
                        // load shift register: {stop, data[7:0], start}
                        tx_shift <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0};
                        tx_bitcnt <= 4'd0;
                        tx_clkcnt <= 6'd0;
                        tx_state  <= TX_BUSY;
                        // remove byte from FIFO
                        tx_rd_ptr <= tx_rd_ptr + 2'd1;
                        tx_cnt    <= tx_cnt - 3'd1;
                    end
                end
                TX_BUSY: begin
                    // output current LSB of shift register
                    txd_o <= tx_shift[0];
                    if (tx_clkcnt == 6'd63) begin
                        tx_clkcnt <= 6'd0;
                        if (tx_bitcnt == 4'd9) begin
                            // frame finished
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_bitcnt <= tx_bitcnt + 4'd1;
                            tx_shift  <= tx_shift >> 1;
                        end
                    end else begin
                        tx_clkcnt <= tx_clkcnt + 6'd1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                    txd_o    <= 1'b1;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt; // 0..4

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];

    // FIFO read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else if (rx_rd_i && (rx_cnt != 3'd0)) begin
            rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_cnt    <= rx_cnt - 3'd1;
        end
    end

    // rts_o indicates FIFO full (may be delayed up to 4 cycles)
    assign rts_o = (rx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Receiver state machine (asynchronous start detection)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    rx_state_t   rx_state;
    logic [5:0]  rx_clkcnt;   // counts 0..63 (or 32 for half‑bit)
    logic [2:0]  rx_bitcnt;   // 0..7 data bits
    logic [7:0]  rx_shift;    // received byte
    logic        byte_ready;  // one‑cycle pulse when a byte is complete
    logic        rxd_sync;    // 1‑cycle delayed version of rxd_i
    logic        rxd_prev;    // previous value of rxd_i

    // synchronise and detect edge
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 1'b1;
            rxd_prev <= 1'b1;
        end else begin
            rxd_sync <= rxd_i;
            rxd_prev <= rxd_sync;
        end
    end

    // receiver FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state   <= RX_IDLE;
            rx_clkcnt  <= 6'd0;
            rx_bitcnt  <= 3'd0;
            rx_shift   <= 8'd0;
            byte_ready <= 1'b0;
        end else begin
            byte_ready <= 1'b0; // default
            case (rx_state)
                RX_IDLE: begin
                    // look for a falling edge (idle high -> start 0)
                    if (rxd_prev == 1'b1 && rxd_sync == 1'b0) begin
                        rx_state  <= RX_START;
                        rx_clkcnt <= 6'd32; // half‑bit to sample in middle
                    end
                end
                RX_START: begin
                    if (rx_clkcnt == 6'd0) begin
                        // start bit confirmed (should be 0)
                        rx_state  <= RX_DATA;
                        rx_bitcnt <= 3'd0;
                        rx_clkcnt <= 6'd64; // full bit period for first data bit
                    end else begin
                        rx_clkcnt <= rx_clkcnt - 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_clkcnt == 6'd0) begin
                        // sample data bit
                        rx_shift[rx_bitcnt] <= rxd_sync;
                        if (rx_bitcnt == 3'd7) begin
                            // all data bits received, move to stop
                            rx_state  <= RX_STOP;
                            rx_clkcnt <= 6'd64;
                        end else begin
                            rx_bitcnt <= rx_bitcnt + 3'd1;
                            rx_clkcnt <= 6'd64;
                        end
                    end else begin
                        rx_clkcnt <= rx_clkcnt - 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_clkcnt == 6'd0) begin
                        // stop bit sampled (ignored)
                        byte_ready <= 1'b1; // signal byte ready
                        rx_state   <= RX_IDLE;
                    end else begin
                        rx_clkcnt <= rx_clkcnt - 6'd1;
                    end
                end
                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase
        end
    end

    // write received byte into FIFO (if not full)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= 2'd0;
        end else if (byte_ready) begin
            if (rx_cnt != 3'd4) begin
                rx_fifo_mem[rx_wr_ptr] <= rx_shift;
                rx_wr_ptr <= rx_wr_ptr + 2'd1;
                rx_cnt    <= rx_cnt + 3'd1;
            end
            // else discard when FIFO full
        end
    end

endmodule
