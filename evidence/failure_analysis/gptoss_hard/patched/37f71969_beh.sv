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
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W = $clog2(FIFO_DEPTH); // 2
    localparam int BIT_PERIOD = 64; // clk cycles per UART bit
    localparam int BIT_CNTR_W = $clog2(BIT_PERIOD); // 6

    // ------------------------------------------------------------
    // Type definitions
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        TX_IDLE,
        TX_BUSY
    } tx_state_e;

    typedef enum logic [0:0] {
        RX_IDLE,
        RX_BUSY
    } rx_state_e;

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0] tx_fifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] tx_wr_ptr;
    logic [FIFO_PTR_W-1:0] tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [FIFO_DEPTH];
    logic [FIFO_PTR_W-1:0] rx_wr_ptr;
    logic [FIFO_PTR_W-1:0] rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    tx_state_e tx_state;
    logic [5:0] tx_bit_clk_cnt;               // 0..63
    logic [3:0] tx_bit_idx;                   // 0..9 (max 9)
    logic [9:0] tx_shift_reg;                 // start, data, stop

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    rx_state_e rx_state;
    logic [5:0] rx_bit_clk_cnt;                // 0..63
    logic [3:0] rx_bit_idx;                  // 0..9
    logic [7:0] rx_shift_reg;                 // data bits assembled

    // ------------------------------------------------------------
    // Input synchronizer for rxd_i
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
    // Transmit FIFO write side
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= '0;
        end else begin
            if (tx_wr_i && (tx_cnt < FIFO_DEPTH)) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO read side (pop at start of frame)
    // ------------------------------------------------------------
    function automatic logic [7:0] tx_fifo_pop();
        logic [7:0] data;
        data = tx_fifo_mem[tx_rd_ptr];
        return data;
    endfunction

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state        <= TX_IDLE;
            tx_bit_clk_cnt  <= '0;
            tx_bit_idx      <= '0;
            tx_shift_reg    <= 10'b11_1111_1111; // idle (=1)
            txd_o           <= 1'b1;
            tx_rd_ptr       <= '0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1; // idle line
                    if (!cts_i && (tx_cnt != 0)) begin
                        // start new frame
                        tx_shift_reg <= {1'b1,               // stop bit
                                         tx_fifo_pop(),      // data byte
                                         1'b0};              // start bit
                        // pop FIFO
                        tx_rd_ptr   <= tx_rd_ptr + 1'b1;
                        tx_cnt      <= tx_cnt - 1'b1;
                        // initialise counters
                        tx_bit_idx      <= 4'd0;
                        tx_bit_clk_cnt  <= 6'd0;
                        tx_state        <= TX_BUSY;
                        txd_o           <= 1'b0; // start bit immediately
                    end
                end
                TX_BUSY: begin
                    // hold current bit for BIT_PERIOD cycles
                    if (tx_bit_clk_cnt == BIT_PERIOD-1) begin
                        // move to next bit
                        tx_bit_clk_cnt <= 6'd0;
                        tx_bit_idx     <= tx_bit_idx + 1'b1;
                        if (tx_bit_idx == 4'd9) begin
                            // last bit (stop) just finished
                            tx_state <= TX_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            // output next bit
                            txd_o <= tx_shift_reg[tx_bit_idx+1];
                        end
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO write side (push after complete frame)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= '0;
            rx_cnt    <= '0;
        end else begin
            // push is performed in the receive state machine when a byte is ready
            // handled there
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO read side
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_cnt    <= '0;
        end else begin
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state       <= RX_IDLE;
            rx_bit_clk_cnt <= '0;
            rx_bit_idx     <= '0;
            rx_shift_reg   <= '0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    // detect falling edge (start bit)
                    if (rxd_sync_1 && !rxd_sync_0) begin
                        // start bit detected
                        rx_state       <= RX_BUSY;
                        rx_bit_idx     <= 4'd0; // start bit index
                        rx_bit_clk_cnt <= 6'd0;
                    end
                end
                RX_BUSY: begin
                    // count bit periods
                    if (rx_bit_clk_cnt == BIT_PERIOD-1 || (rx_bit_idx == 4'd9 && rx_bit_clk_cnt == 6'd31)) begin
                        rx_bit_clk_cnt <= 6'd0;
                        // advance to next bit
                        if (rx_bit_idx == 4'd9) begin
                            // complete frame received
                            // assemble byte (bits 1..8 are in rx_shift_reg)
                            if (rx_cnt < FIFO_DEPTH) begin
                                rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr <= rx_wr_ptr + 1'b1;
                                rx_cnt    <= rx_cnt + 1'b1;
                            end
                            // return to idle (possible new start can be detected next cycle)
                            rx_state <= RX_IDLE;
                        end else begin
                            // sample next bit in the middle of its period
                            // move to next bit index
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                        end
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end

                    // Sample data bits at middle of bit period (count == 31)
                    if (rx_bit_clk_cnt == (BIT_PERIOD/2)-1) begin
                        if (rx_bit_idx >= 4'd1 && rx_bit_idx <= 4'd8) begin
                            // capture data bit (LSB first)
                            rx_shift_reg[rx_bit_idx-1] <= rxd_sync_1;
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Output combinational logic
    // ------------------------------------------------------------
    // Transmit FIFO full flag
    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    // Receive FIFO empty flag
    assign rx_empty_o = (rx_cnt == 0);

    // Output oldest received byte
    assign rx_data_o = rx_fifo_mem[rx_rd_ptr];

    // RTS output (may be delayed up to 4 cycles – direct assignment satisfies)
    assign rts_o = (rx_cnt == FIFO_DEPTH);

endmodule
