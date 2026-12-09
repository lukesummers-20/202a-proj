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
    localparam int TX_FIFO_DEPTH = 4;
    localparam int TX_PTR_W     = $clog2(TX_FIFO_DEPTH);

    logic [7:0]               tx_fifo_mem [TX_FIFO_DEPTH];
    logic [TX_PTR_W-1:0]      tx_wr_ptr;
    logic [TX_PTR_W-1:0]      tx_rd_ptr;
    logic [$clog2(TX_FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= '0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end
        end
    end

    assign tx_full_o = (tx_cnt == TX_FIFO_DEPTH);

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t   tx_state;
    logic [5:0]  tx_bit_clk_cnt;   // 0..63
    logic [2:0]  tx_bit_cnt;       // 0..7
    logic [7:0]  tx_shift_reg;
    logic        tx_start_pulse;  // one‑cycle pulse when a new frame begins

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state        <= TX_IDLE;
            tx_bit_clk_cnt  <= '0;
            tx_bit_cnt      <= '0;
            tx_shift_reg    <= '0;
            tx_start_pulse  <= 1'b0;
            txd_o           <= 1'b1; // idle high
        end else begin
            tx_start_pulse <= 1'b0; // default

            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    // start a new frame if allowed
                    if (!cts_i && tx_cnt != 0) begin
                        // pop FIFO
                        tx_shift_reg   <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr      <= tx_rd_ptr + 1'b1;
                        tx_cnt         <= tx_cnt - 1'b1;
                        tx_state       <= TX_START;
                        tx_bit_clk_cnt <= 6'd0;
                        tx_start_pulse <= 1'b1;
                    end
                end

                TX_START: begin
                    txd_o <= 1'b0; // start bit
                    if (tx_bit_clk_cnt == 6'd63) begin
                        tx_state       <= TX_DATA;
                        tx_bit_clk_cnt <= 6'd0;
                        tx_bit_cnt     <= 3'd0;
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end

                TX_DATA: begin
                    txd_o <= tx_shift_reg[0];
                    if (tx_bit_clk_cnt == 6'd63) begin
                        // shift right after the bit period
                        tx_shift_reg <= {1'b0, tx_shift_reg[7:1]};
                        if (tx_bit_cnt == 3'd7) begin
                            tx_state       <= TX_STOP;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                        end
                        tx_bit_clk_cnt <= 6'd0;
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end

                TX_STOP: begin
                    txd_o <= 1'b1; // stop bit (idle level)
                    if (tx_bit_clk_cnt == 6'd63) begin
                        tx_state       <= TX_IDLE;
                        tx_bit_clk_cnt <= 6'd0;
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end

                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    localparam int RX_FIFO_DEPTH = 4;
    localparam int RX_PTR_W     = $clog2(RX_FIFO_DEPTH);

    logic [7:0]               rx_fifo_mem [RX_FIFO_DEPTH];
    logic [RX_PTR_W-1:0]      rx_wr_ptr;
    logic [RX_PTR_W-1:0]      rx_rd_ptr;
    logic [$clog2(RX_FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // read side (rx_data_o)
    assign rx_data_o = rx_fifo_mem[rx_rd_ptr];
    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == RX_FIFO_DEPTH);

    // remove side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_cnt    <= '0;
        end else begin
            if (rx_rd_i && !rx_empty_o) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Receive state machine (assumes 64‑clk bit time)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    rx_state_t   rx_state;
    logic [5:0]  rx_bit_clk_cnt;   // 0..63
    logic [2:0]  rx_bit_cnt;       // 0..7
    logic [7:0]  rx_shift_reg;
    logic        rxd_sync_0, rxd_sync_1; // simple synchronizer
    logic        rxd_prev;               // for edge detection

    // simple 2‑stage synchronizer for rxd_i
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
        end
    end

    // edge detection on synchronized signal
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_prev <= 1'b1;
        end else begin
            rxd_prev <= rxd_sync_1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state       <= RX_IDLE;
            rx_bit_clk_cnt <= '0;
            rx_bit_cnt     <= '0;
            rx_shift_reg   <= '0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_prev == 1'b1 && rxd_sync_1 == 1'b0) begin
                        // detected start bit falling edge
                        rx_state       <= RX_START;
                        rx_bit_clk_cnt <= 6'd0;
                        // do not sample start bit value (assumed 0)
                    end
                end

                RX_START: begin
                    // wait half bit period, then move to data
                    if (rx_bit_clk_cnt == 6'd31) begin
                        rx_state       <= RX_DATA;
                        rx_bit_clk_cnt <= 6'd0;
                        rx_bit_cnt    <= 3'd0;
                        rx_shift_reg  <= 8'd0;
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end
                end

                RX_DATA: begin
                    if (rx_bit_clk_cnt == 6'd31) begin
                        // sample data bit in middle of bit time
                        rx_shift_reg[rx_bit_cnt] <= rxd_sync_1;
                    end
                    if (rx_bit_clk_cnt == 6'd63) begin
                        if (rx_bit_cnt == 3'd7) begin
                            rx_state       <= RX_STOP;
                        end else begin
                            rx_bit_cnt    <= rx_bit_cnt + 1'b1;
                        end
                        rx_bit_clk_cnt <= 6'd0;
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end
                end

                RX_STOP: begin
                    // wait for stop bit duration
                    if (rx_bit_clk_cnt == 6'd63) begin
                        // Frame complete – push to FIFO if there is space
                        if (rx_cnt != RX_FIFO_DEPTH) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 1'b1;
                            rx_cnt    <= rx_cnt + 1'b1;
                        end
                        rx_state       <= RX_IDLE;
                        rx_bit_clk_cnt <= 6'd0;
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end
                end

                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
