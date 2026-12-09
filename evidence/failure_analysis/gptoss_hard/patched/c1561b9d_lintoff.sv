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
    // Parameters
    // ------------------------------------------------------------
    localparam FIFO_DEPTH = 4;
    localparam CNT_W      = $clog2(FIFO_DEPTH+1); // enough bits for 0..4

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0] tx_fifo [FIFO_DEPTH-1:0];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [CNT_W-1:0] tx_cnt; // number of bytes stored

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= '0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr           <= tx_wr_ptr + 2'd1;
                tx_cnt              <= tx_cnt + 1;
            end
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t   tx_state, tx_state_nxt;
    logic [5:0] tx_baud_cnt;          // 0..63
    logic [2:0] tx_bit_idx;           // 0..7
    logic [7:0] tx_shift_reg;
    logic       txd_reg;

    // default assignments
    always_comb begin
        tx_state_nxt = tx_state;
        txd_reg      = 1'b1; // idle high
        // default keep counters
        // they will be overridden per state
    end

    // sequential part
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_baud_cnt   <= 6'd0;
            tx_bit_idx    <= 3'd0;
            tx_shift_reg  <= 8'd0;
            txd_reg       <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_reg <= 1'b1;
                    if (!cts_i && (tx_cnt != 0)) begin
                        // start new frame, pop FIFO
                        tx_shift_reg <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 1;
                        tx_state     <= TX_START;
                        tx_baud_cnt  <= 6'd0;
                        txd_reg      <= 1'b0; // start bit
                    end
                end
                TX_START: begin
                    txd_reg <= 1'b0;
                    if (tx_baud_cnt == 6'd63) begin
                        tx_state    <= TX_DATA;
                        tx_baud_cnt <= 6'd0;
                        tx_bit_idx  <= 3'd0;
                        txd_reg     <= tx_shift_reg[0];
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 1;
                    end
                end
                TX_DATA: begin
                    txd_reg <= tx_shift_reg[tx_bit_idx];
                    if (tx_baud_cnt == 6'd63) begin
                        tx_baud_cnt <= 6'd0;
                        if (tx_bit_idx == 3'd7) begin
                            tx_state   <= TX_STOP;
                            txd_reg    <= 1'b1; // stop bit
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1;
                        end
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 1;
                    end
                end
                TX_STOP: begin
                    txd_reg <= 1'b1;
                    if (tx_baud_cnt == 6'd63) begin
                        tx_state    <= TX_IDLE;
                        tx_baud_cnt <= 6'd0;
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    assign txd_o   = txd_reg;
    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0] rx_fifo [FIFO_DEPTH-1:0];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [CNT_W-1:0] rx_cnt; // number of bytes stored

    // ------------------------------------------------------------
    // Receive synchronizer (2‑stage)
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

    // ------------------------------------------------------------
    // Receive state machine (parameter‑tolerant 64‑clk bit time)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    rx_state_t   rx_state, rx_state_nxt;
    logic [5:0] rx_baud_cnt;          // 0..63
    logic [2:0] rx_bit_idx;            // 0..7
    logic [7:0] rx_shift_reg;
    logic       start_edge;

    // detect falling edge on synchronized line
    assign start_edge = (rxd_sync_1 == 1'b1) && (rxd_sync_0 == 1'b0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_baud_cnt <= 6'd0;
            rx_bit_idx  <= 3'd0;
            rx_shift_reg<= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        // start bit detected
                        rx_state    <= RX_START;
                        rx_baud_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    // wait half bit (32 cycles) then sample start bit
                    if (rx_baud_cnt == 6'd31) begin
                        if (rxd_sync_1 == 1'b0) begin
                            // valid start, move to data
                            rx_state    <= RX_DATA;
                            rx_baud_cnt <= 6'd0;
                            rx_bit_idx  <= 3'd0;
                            rx_shift_reg<= 8'd0;
                        end else begin
                            // false start, go back to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1;
                    end
                end
                RX_DATA: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_1;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state    <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 1;
                        end
                        rx_baud_cnt <= 6'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1;
                    end
                end
                RX_STOP: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // stop bit period finished; store byte if space
                        if (rx_cnt < FIFO_DEPTH) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr           <= rx_wr_ptr + 2'd1;
                            rx_cnt              <= rx_cnt + 1;
                        end
                        // return to idle, ready for next start
                        rx_state    <= RX_IDLE;
                        rx_baud_cnt <= 6'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO read interface
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= '0;
        end else begin
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 1;
            end
        end
    end

    // output data (oldest byte)
    assign rx_data_o   = rx_fifo[rx_rd_ptr];
    assign rx_empty_o  = (rx_cnt == 0);
    assign rts_o       = (rx_cnt == FIFO_DEPTH);
endmodule
