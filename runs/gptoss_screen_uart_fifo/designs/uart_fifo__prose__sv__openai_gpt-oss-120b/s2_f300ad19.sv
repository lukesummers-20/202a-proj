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
    // Typedefs
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START_HALF,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_cnt;                     // 0..4
    logic       tx_full_flag;              // combinational full
    logic       tx_empty_flag;             // combinational empty

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_cnt;                     // 0..4

    // ------------------------------------------------------------
    // TX logic
    // ------------------------------------------------------------
    tx_state_t   tx_state, tx_state_nxt;
    logic [5:0]  tx_baud_cnt;               // 0..63
    logic [5:0]  tx_baud_cnt_nxt;
    logic [7:0]  tx_shift_reg;
    logic [7:0]  tx_shift_reg_nxt;

    // ------------------------------------------------------------
    // RX logic
    // ------------------------------------------------------------
    rx_state_t   rx_state, rx_state_nxt;
    logic [5:0]  rx_baud_cnt, rx_baud_cnt_nxt;
    logic [2:0]  rx_bit_idx, rx_bit_idx_nxt; // 0..7
    logic [7:0] rx_shift_reg, rx_shift_reg_nxt;
    logic        rxd_sync_0, rxd_sync_1;
    logic        rxd_falling_edge;

    // ------------------------------------------------------------
    // Output registers
    // ------------------------------------------------------------
    logic        txd_o_reg;
    logic        rts_o_reg;
    logic        rx_empty_o_reg;
    logic        tx_full_o_reg;

    // ------------------------------------------------------------
    // Assignments to top-level ports
    // ------------------------------------------------------------
    assign txd_o      = txd_o_reg;
    assign tx_full_o  = tx_full_o_reg;
    assign rx_empty_o = rx_empty_o_reg;
    assign rts_o      = rts_o_reg;
    assign rx_data_o  = (rx_cnt != 0) ? rx_fifo_mem[rx_rd_ptr] : 8'd0;

    // ------------------------------------------------------------
    // Input synchronizer for rxd_i
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
        end
    end

    assign rxd_falling_edge = (rxd_sync_1 == 1'b1) && (rxd_sync_0 == 1'b0);

    // ------------------------------------------------------------
    // TX FIFO write logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else begin
            // default hold
            logic [1:0] wr_ptr_nxt = tx_wr_ptr;
            logic [1:0] rd_ptr_nxt = tx_rd_ptr;
            logic [2:0] cnt_nxt    = tx_cnt;

            // Write side
            if (tx_wr_i && (tx_cnt < 3'd4)) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                wr_ptr_nxt = tx_wr_ptr + 2'd1;
                cnt_nxt    = tx_cnt + 3'd1;
            end

            // Pop side – when a frame starts
            if (tx_state == TX_IDLE && (tx_cnt != 0) && (cts_i == 1'b0)) begin
                // Will be popped in tx_state transition logic
                // Defer count update to that block.
            end

            // Update pointers and count after possible pop (handled later)
            tx_wr_ptr <= wr_ptr_nxt;
            tx_rd_ptr <= rd_ptr_nxt;
            tx_cnt    <= cnt_nxt;
        end
    end

    // ------------------------------------------------------------
    // TX state machine
    // ------------------------------------------------------------
    always_comb begin
        // defaults
        tx_state_nxt   = tx_state;
        tx_baud_cnt_nxt = tx_baud_cnt;
        tx_shift_reg_nxt = tx_shift_reg;
        txd_o_reg      = 1'b1;           // idle line high
        // default full flag
        tx_full_flag   = (tx_cnt == 3'd4);
        // default pop handling: none
        // ----------------------------------------------------
        case (tx_state)
            TX_IDLE: begin
                txd_o_reg = 1'b1;
                // start new frame if possible
                if ((tx_cnt != 0) && (cts_i == 1'b0)) begin
                    // pop byte
                    tx_shift_reg_nxt = tx_fifo_mem[tx_rd_ptr];
                    // Prepare for next cycle pop
                    // (Will decrement count in sequential block)
                    tx_state_nxt = TX_START;
                    tx_baud_cnt_nxt = 6'd63; // start counting first bit
                end
            end
            TX_START: begin
                txd_o_reg = 1'b0; // start bit
                if (tx_baud_cnt == 0) begin
                    tx_state_nxt = TX_DATA;
                    tx_baud_cnt_nxt = 6'd63;
                    // prepare shift reg for data bits
                end else begin
                    tx_baud_cnt_nxt = tx_baud_cnt - 6'd1;
                end
            end
            TX_DATA: begin
                txd_o_reg = tx_shift_reg[0];
                if (tx_baud_cnt == 0) begin
                    // shift right
                    tx_shift_reg_nxt = {1'b0, tx_shift_reg[7:1]};
                    if (tx_shift_reg[0] == 1'b0) begin
                        // last data bit transmitted when shift becomes zero after 8 shifts
                    end
                    // bit count handled by shift register emptiness
                    // Determine if all bits sent
                    if (tx_shift_reg == 8'd0) begin
                        // after transmitting last bit (when shift register becomes zero after shift)
                        // next state is STOP
                        tx_state_nxt = TX_STOP;
                        tx_baud_cnt_nxt = 6'd63;
                    end else begin
                        // continue data bits
                        tx_baud_cnt_nxt = 6'd63;
                    end
                end else begin
                    tx_baud_cnt_nxt = tx_baud_cnt - 6'd1;
                end
            end
            TX_STOP: begin
                txd_o_reg = 1'b1; // stop bit
                if (tx_baud_cnt == 0) begin
                    tx_state_nxt = TX_IDLE;
                    // no further action; FIFO count already decremented when start began
                end else begin
                    tx_baud_cnt_nxt = tx_baud_cnt - 6'd1;
                end
            end
            default: begin
                tx_state_nxt = TX_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic for TX FSM and FIFO count update
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_baud_cnt   <= 6'd0;
            tx_shift_reg  <= 8'd0;
            txd_o_reg     <= 1'b1;
            tx_full_o_reg <= 1'b0;
        end else begin
            tx_state      <= tx_state_nxt;
            tx_baud_cnt   <= tx_baud_cnt_nxt;
            tx_shift_reg  <= tx_shift_reg_nxt;

            // Handle FIFO count decrement when a frame starts (pop)
            if (tx_state == TX_IDLE && (tx_cnt != 0) && (cts_i == 1'b0)) begin
                // pop one byte
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
                tx_cnt    <= tx_cnt - 3'd1;
            end

            // Update full flag output (registered, one cycle after change)
            tx_full_o_reg <= (tx_cnt == 3'd4);
        end
    end

    // ------------------------------------------------------------
    // RX FIFO read/write logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else begin
            // default
            logic [1:0] wr_ptr_nxt = rx_wr_ptr;
            logic [1:0] rd_ptr_nxt = rx_rd_ptr;
            logic [2:0] cnt_nxt    = rx_cnt;

            // Host read
            if (rx_rd_i && (rx_cnt != 0)) begin
                rd_ptr_nxt = rx_rd_ptr + 2'd1;
                cnt_nxt    = rx_cnt - 3'd1;
            end

            // Receive push (handled in RX FSM below after byte complete)
            // will be applied via separate always block

            rx_wr_ptr <= wr_ptr_nxt;
            rx_rd_ptr <= rd_ptr_nxt;
            rx_cnt    <= cnt_nxt;
        end
    end

    // ------------------------------------------------------------
    // RX state machine
    // ------------------------------------------------------------
    always_comb begin
        // defaults
        rx_state_nxt    = rx_state;
        rx_baud_cnt_nxt = rx_baud_cnt;
        rx_shift_reg_nxt = rx_shift_reg;
        rx_bit_idx_nxt   = rx_bit_idx;

        case (rx_state)
            RX_IDLE: begin
                if (rxd_falling_edge) begin
                    // Start detection
                    rx_state_nxt    = RX_START_HALF;
                    rx_baud_cnt_nxt = 6'd31; // half bit (32 cycles) minus 1 because we count down inclusive
                end
            end
            RX_START_HALF: begin
                if (rx_baud_cnt == 0) begin
                    // Sample start bit in middle
                    if (rxd_sync_1 == 1'b0) begin
                        // Valid start, move to data bits
                        rx_state_nxt    = RX_DATA;
                        rx_baud_cnt_nxt = 6'd63;
                        rx_bit_idx_nxt   = 3'd0;
                        rx_shift_reg_nxt = 8'd0;
                    end else begin
                        // False start, go back idle
                        rx_state_nxt = RX_IDLE;
                    end
                end else begin
                    rx_baud_cnt_nxt = rx_baud_cnt - 6'd1;
                end
            end
            RX_DATA: begin
                if (rx_baud_cnt == 0) begin
                    // Sample data bit
                    rx_shift_reg_nxt = {rxd_sync_1, rx_shift_reg[7:1]}; // shift in LSB first
                    if (rx_bit_idx == 3'd7) begin
                        // All data bits received, move to stop
                        rx_state_nxt    = RX_STOP;
                        rx_baud_cnt_nxt = 6'd63;
                    end else begin
                        // Next data bit
                        rx_bit_idx_nxt   = rx_bit_idx + 3'd1;
                        rx_baud_cnt_nxt = 6'd63;
                    end
                end else begin
                    rx_baud_cnt_nxt = rx_baud_cnt - 6'd1;
                end
            end
            RX_STOP: begin
                if (rx_baud_cnt == 0) begin
                    // Sample stop bit (no action needed for value)
                    // Push byte into FIFO if not full
                    if (rx_cnt != 3'd4) begin
                        // write byte
                        rx_fifo_mem[rx_wr_ptr] = rx_shift_reg;
                        // increment write pointer & count (will be reflected next cycle)
                    end
                    // After push, return to idle (ready for next start)
                    rx_state_nxt = RX_IDLE;
                end else begin
                    rx_baud_cnt_nxt = rx_baud_cnt - 6'd1;
                end
            end
            default: rx_state_nxt = RX_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic for RX FSM and FIFO write
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state       <= RX_IDLE;
            rx_baud_cnt    <= 6'd0;
            rx_shift_reg   <= 8'd0;
            rx_bit_idx     <= 3'd0;
            rx_empty_o_reg <= 1'b1;
            rts_o_reg      <= 1'b0;
        end else begin
            rx_state    <= rx_state_nxt;
            rx_baud_cnt <= rx_baud_cnt_nxt;
            rx_shift_reg<= rx_shift_reg_nxt;
            rx_bit_idx  <= rx_bit_idx_nxt;

            // FIFO write handling (from STOP state)
            if (rx_state == RX_STOP && rx_baud_cnt == 0) begin
                if (rx_cnt != 3'd4) begin
                    // write byte already stored in mem block above
                    rx_wr_ptr <= rx_wr_ptr + 2'd1;
                    rx_cnt    <= rx_cnt + 3'd1;
                end
            end

            // Update status flags (registered)
            rx_empty_o_reg <= (rx_cnt == 3'd0);
            // rts_o may be delayed up to 4 cycles; we simply register it
            rts_o_reg      <= (rx_cnt == 3'd4);
        end
    end

endmodule
