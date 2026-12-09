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

    // ----------------------------------------------------
    // Transmit FIFO (depth 4)
    // ----------------------------------------------------
    logic [7:0] tx_fifo_mem[0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt; // 0..4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else if (tx_wr_i) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 2'd1;
            tx_cnt    <= tx_cnt + 3'd1;
        end
    end

    // ----------------------------------------------------
    // Transmit state machine
    // ----------------------------------------------------
    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t tx_state, tx_state_next;

    logic [9:0] tx_shift_reg; // start + 8 data + stop
    logic [5:0] tx_baud_cnt; // counts 64 cycles (0..63)
    logic [3:0] tx_bit_cnt;  // 0..9

    // Outputs
    assign txd_o = (tx_state == TX_BUSY) ? tx_shift_reg[0] : 1'b1;
    assign tx_full_o = (tx_cnt == 3'd4);

    // State transition and registers
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state     <= TX_IDLE;
            tx_shift_reg <= 10'd0;
            tx_baud_cnt  <= 6'd0;
            tx_bit_cnt   <= 4'd0;
            tx_rd_ptr    <= 2'd0;
        end else begin
            tx_state <= tx_state_next;

            if (tx_state == TX_BUSY) begin
                if (tx_baud_cnt == 6'd1) begin
                    // end of current bit, shift
                    tx_shift_reg <= {1'b1, tx_shift_reg[9:1]}; // shift right, MSB fills with stop (1)
                    tx_bit_cnt   <= tx_bit_cnt + 4'd1;
                    tx_baud_cnt  <= 6'd64;
                end else begin
                    tx_baud_cnt <= tx_baud_cnt - 6'd1;
                end
                // finish frame
                if (tx_bit_cnt == 4'd9 && tx_baud_cnt == 6'd1) begin
                    // after sending stop bit we will go idle next cycle
                end
            end else begin // IDLE
                // nothing to do
            end
        end
    end

    // Next‑state logic (combinational)
    always_comb begin
        tx_state_next = tx_state;
        case (tx_state)
            TX_IDLE: begin
                if (!cts_i && tx_cnt != 3'd0) begin
                    // start new frame
                    tx_state_next = TX_BUSY;
                end
            end
            TX_BUSY: begin
                if (tx_bit_cnt == 4'd9 && tx_baud_cnt == 6'd1) begin
                    // frame completed
                    tx_state_next = TX_IDLE;
                end
            end
        endcase
    end

    // Load shift register and FIFO pop when a frame starts
    always_ff @(posedge clk) begin
        if (rst) begin
            // nothing
        end else if (tx_state == TX_IDLE && tx_state_next == TX_BUSY) begin
            // load shift register with start, data, stop
            tx_shift_reg <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0}; // MSB stop, LSB start
            tx_baud_cnt  <= 6'd64;
            tx_bit_cnt   <= 4'd0;
            // pop FIFO (byte no longer counts)
            tx_rd_ptr <= tx_rd_ptr + 2'd1;
            tx_cnt    <= tx_cnt - 3'd1;
        end
    end

    // ----------------------------------------------------
    // Receive synchronizer
    // ----------------------------------------------------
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

    // ----------------------------------------------------
    // Receive FIFO (depth 4)
    // ----------------------------------------------------
    logic [7:0] rx_fifo_mem[0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt; // 0..4

    // Read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else if (rx_rd_i && rx_cnt != 3'd0) begin
            rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_cnt    <= rx_cnt - 3'd1;
        end
    end

    // ----------------------------------------------------
    // Receive state machine
    // ----------------------------------------------------
    typedef enum logic [0:0] {RX_IDLE, RX_BUSY} rx_state_t;
    rx_state_t rx_state, rx_state_next;

    logic [5:0]  rx_baud_cnt; // 64-cycle counter
    logic [3:0]  rx_bit_cnt;  // 0..9
    logic [7:0]  rx_shift_reg;
    logic        prev_rxd_sync; // for edge detection

    // Output assignments
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];
    assign rts_o      = (rx_cnt == 3'd4);

    // Edge detection for start bit
    always_ff @(posedge clk) begin
        if (rst)
            prev_rxd_sync <= 1'b1;
        else
            prev_rxd_sync <= rxd_sync_1;
    end

    // State registers
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_baud_cnt   <= 6'd0;
            rx_bit_cnt    <= 4'd0;
            rx_shift_reg  <= 8'd0;
        end else begin
            rx_state <= rx_state_next;

            if (rx_state == RX_BUSY) begin
                if (rx_baud_cnt == 6'd1) begin
                    // Sample current bit
                    if (rx_bit_cnt >= 4'd1 && rx_bit_cnt <= 4'd8) begin
                        rx_shift_reg[rx_bit_cnt-4'd1] <= rxd_sync_1;
                    end
                    // Advance
                    rx_bit_cnt   <= rx_bit_cnt + 4'd1;
                    rx_baud_cnt  <= 6'd64;
                end else begin
                    rx_baud_cnt <= rx_baud_cnt - 6'd1;
                end
                // Frame complete after stop bit (bit 9)
                if (rx_bit_cnt == 4'd9 && rx_baud_cnt == 6'd1) begin
                    // store byte if space
                    if (rx_cnt != 3'd4) begin
                        rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                        rx_wr_ptr <= rx_wr_ptr + 2'd1;
                        rx_cnt    <= rx_cnt + 3'd1;
                    end
                end
            end else begin // RX_IDLE
                // nothing
            end
        end
    end

    // Next‑state logic (combinational)
    always_comb begin
        rx_state_next = rx_state;
        case (rx_state)
            RX_IDLE: begin
                if (prev_rxd_sync == 1'b1 && rxd_sync_1 == 1'b0) begin
                    // detected falling edge => start bit
                    rx_state_next = RX_BUSY;
                end
            end
            RX_BUSY: begin
                if (rx_bit_cnt == 4'd9 && rx_baud_cnt == 6'd1) begin
                    // frame finished, return to idle
                    rx_state_next = RX_IDLE;
                end
            end
        endcase
    end

    // Load counters when a new frame starts
    always_ff @(posedge clk) begin
        if (rst) begin
            // nothing
        end else if (rx_state == RX_IDLE && rx_state_next == RX_BUSY) begin
            rx_baud_cnt <= 6'd64; // first bit (start) sampling after 64 cycles
            rx_bit_cnt  <= 4'd0;
            rx_shift_reg <= 8'd0;
        end
    end

endmodule
