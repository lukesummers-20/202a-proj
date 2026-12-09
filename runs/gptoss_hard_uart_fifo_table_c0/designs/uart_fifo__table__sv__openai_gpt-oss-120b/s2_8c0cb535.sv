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
        TX_BUSY
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (depth 4)
    // ------------------------------------------------------------
    localparam int TX_FIFO_DEPTH = 4;
    logic [7:0] tx_fifo [0:TX_FIFO_DEPTH-1];
    logic [$clog2(TX_FIFO_DEPTH)-1:0] tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(TX_FIFO_DEPTH):0]     tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    localparam int RX_FIFO_DEPTH = 4;
    logic [7:0] rx_fifo [0:RX_FIFO_DEPTH-1];
    logic [$clog2(RX_FIFO_DEPTH)-1:0] rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(RX_FIFO_DEPTH):0]   rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------
    tx_state_t   tx_state;
    logic [3:0]  tx_bit_cnt;   // 0..9
    logic [5:0]  tx_clk_cnt;   // 0..63
    logic [9:0]  tx_shift_reg; // start + data[7:0] + stop

    // ------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------
    // Synchronize rxd_i
    logic rxd_sync_0, rxd_sync_1;
    logic rxd_sync_1_d; // previous value

    // Receive state machine
    rx_state_t   rx_state;
    logic [2:0]  rx_bit_idx;   // 0..7
    logic [5:0]  rx_clk_cnt;   // 0..63
    logic [7:0]  rx_shift_reg;
    logic        rx_byte_valid; // one cycle pulse when a byte has been fully received

    // ------------------------------------------------------------
    // Assignments for status outputs
    // ------------------------------------------------------------
    assign tx_full_o  = (tx_cnt == TX_FIFO_DEPTH);
    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == RX_FIFO_DEPTH);

    // ------------------------------------------------------------
    // Output data from receive FIFO (combinational)
    // ------------------------------------------------------------
    always_comb begin
        if (rx_cnt == 0)
            rx_data_o = 8'h00;
        else
            rx_data_o = rx_fifo[rx_rd_ptr];
    end

    // ------------------------------------------------------------
    // Synchronize rxd_i (2‑stage)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
            rxd_sync_1_d <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
            rxd_sync_1_d <= rxd_sync_1;
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO write pointer logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_rd_ptr <= '0;
            tx_cnt    <= '0;
        end else begin
            // default: hold values
            logic [$clog2(TX_FIFO_DEPTH)-1:0] nxt_wr_ptr = tx_wr_ptr;
            logic [$clog2(TX_FIFO_DEPTH)-1:0] nxt_rd_ptr = tx_rd_ptr;
            logic [$clog2(TX_FIFO_DEPTH):0]   nxt_cnt    = tx_cnt;

            // Write request
            if (tx_wr_i) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                nxt_wr_ptr = tx_wr_ptr + 1'b1;
                nxt_cnt = nxt_cnt + 1'b1;
            end

            // Start of transmission consumes one byte
            if (tx_state == TX_IDLE && cts_i == 1'b0 && tx_cnt > 0) begin
                nxt_rd_ptr = tx_rd_ptr + 1'b1;
                nxt_cnt    = nxt_cnt - 1'b1;
            end

            tx_wr_ptr <= nxt_wr_ptr;
            tx_rd_ptr <= nxt_rd_ptr;
            tx_cnt    <= nxt_cnt;
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state     <= TX_IDLE;
            tx_bit_cnt   <= '0;
            tx_clk_cnt   <= '0;
            tx_shift_reg <= 10'b1111111111; // idle high
            txd_o        <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1; // idle high
                    if (cts_i == 1'b0 && tx_cnt > 0) begin
                        // Load shift register with start, data LSB first, stop
                        tx_shift_reg <= {1'b1, tx_fifo[tx_rd_ptr], 1'b0};
                        tx_state   <= TX_BUSY;
                        tx_bit_cnt <= 4'd0;
                        tx_clk_cnt <= 6'd0;
                    end
                end
                TX_BUSY: begin
                    // Output current bit
                    txd_o <= tx_shift_reg[tx_bit_cnt];
                    if (tx_clk_cnt == 6'd63) begin
                        tx_clk_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            tx_state   <= TX_IDLE;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                        end
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO write pointer logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= '0;
            rx_rd_ptr <= '0;
            rx_cnt    <= '0;
        end else begin
            // default hold
            logic [$clog2(RX_FIFO_DEPTH)-1:0] nxt_wr_ptr = rx_wr_ptr;
            logic [$clog2(RX_FIFO_DEPTH)-1:0] nxt_rd_ptr = rx_rd_ptr;
            logic [$clog2(RX_FIFO_DEPTH):0]   nxt_cnt    = rx_cnt;

            // Byte received?
            if (rx_byte_valid) begin
                if (rx_cnt < RX_FIFO_DEPTH) begin
                    rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                    nxt_wr_ptr = rx_wr_ptr + 1'b1;
                    nxt_cnt    = nxt_cnt + 1'b1;
                end
                // else discard (nothing changes)
            end

            // Read request
            if (rx_rd_i && rx_cnt > 0) begin
                nxt_rd_ptr = rx_rd_ptr + 1'b1;
                nxt_cnt    = nxt_cnt - 1'b1;
            end

            rx_wr_ptr <= nxt_wr_ptr;
            rx_rd_ptr <= nxt_rd_ptr;
            rx_cnt    <= nxt_cnt;
        end
    end

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state       <= RX_IDLE;
            rx_clk_cnt     <= 6'd0;
            rx_bit_idx     <= 3'd0;
            rx_shift_reg   <= 8'd0;
            rx_byte_valid  <= 1'b0;
        end else begin
            // default
            rx_byte_valid <= 1'b0;

            case (rx_state)
                RX_IDLE: begin
                    // Detect falling edge (start bit)
                    if (rxd_sync_1 == 1'b0 && rxd_sync_1_d == 1'b1) begin
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // End of start bit
                        rx_state   <= RX_DATA;
                        rx_clk_cnt <= 6'd0;
                        rx_bit_idx <= 3'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                RX_DATA: begin
                    // Sample in the middle of the bit
                    if (rx_clk_cnt == 6'd31) begin
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_1;
                    end
                    if (rx_clk_cnt == 6'd63) begin
                        rx_clk_cnt <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // Full byte received, generate valid pulse
                        rx_byte_valid <= 1'b1;
                        rx_state      <= RX_IDLE;
                        rx_clk_cnt    <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase
        end
    end

endmodule
