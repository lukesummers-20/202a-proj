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
        TX_ACTIVE
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_WAIT_HALF,
        RX_RECEIVING
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    tx_state_t   tx_state,   tx_state_n;
    logic [3:0]  tx_bit_cnt, tx_bit_cnt_n; // 0..9
    logic [5:0]  tx_clk_cnt, tx_clk_cnt_n; // 0..63
    logic [7:0]  tx_shift_reg, tx_shift_reg_n;

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    rx_state_t   rx_state,   rx_state_n;
    logic [3:0]  rx_bit_cnt, rx_bit_cnt_n; // 0..9
    logic [5:0]  rx_clk_cnt, rx_clk_cnt_n; // counter for sampling
    logic [7:0]  rx_shift_reg, rx_shift_reg_n;

    // ------------------------------------------------------------
    // Synchronizer for asynchronous RX line
    // ------------------------------------------------------------
    logic [1:0] rxd_sync;

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign tx_full_o   = (tx_cnt == 3'd4);
    assign rx_empty_o  = (rx_cnt == 3'd0);
    assign rts_o       = (rx_cnt == 3'd4);
    assign rx_data_o   = rx_fifo[rx_rd_ptr];

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // Reset all registers
            tx_wr_ptr      <= 2'd0;
            tx_rd_ptr      <= 2'd0;
            tx_cnt         <= 3'd0;
            tx_state       <= TX_IDLE;
            tx_bit_cnt     <= 4'd0;
            tx_clk_cnt     <= 6'd0;
            tx_shift_reg   <= 8'd0;

            rx_wr_ptr      <= 2'd0;
            rx_rd_ptr      <= 2'd0;
            rx_cnt         <= 3'd0;
            rx_state       <= RX_IDLE;
            rx_bit_cnt     <= 4'd0;
            rx_clk_cnt     <= 6'd0;
            rx_shift_reg   <= 8'd0;

            rxd_sync       <= 2'b11; // idle high
        end else begin
            // ---- RX synchronizer ----
            rxd_sync[0] <= rxd_i;
            rxd_sync[1] <= rxd_sync[0];

            // ---- Transmit FIFO write ----
            if (tx_wr_i && (tx_cnt < 3'd4)) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end

            // ---- Receive FIFO write (done after a byte is fully received) ----
            // (Handled in state machine below)

            // ---- Transmit state machine ----
            tx_state       <= tx_state_n;
            tx_bit_cnt     <= tx_bit_cnt_n;
            tx_clk_cnt     <= tx_clk_cnt_n;
            tx_shift_reg   <= tx_shift_reg_n;

            // ---- Receive state machine ----
            rx_state       <= rx_state_n;
            rx_bit_cnt     <= rx_bit_cnt_n;
            rx_clk_cnt     <= rx_clk_cnt_n;
            rx_shift_reg   <= rx_shift_reg_n;

            // ---- Transmit FIFO pop for new frame ----
            if (tx_state == TX_IDLE && cts_i == 1'b0 && tx_cnt > 3'd0) begin
                // Dequeue byte and start transmission
                tx_shift_reg <= tx_fifo[tx_rd_ptr];
                tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                tx_cnt       <= tx_cnt - 3'd1;
                tx_state     <= TX_ACTIVE;
                tx_bit_cnt   <= 4'd0;
                tx_clk_cnt   <= 6'd0; // start counting for start bit
            end

            // ---- Receive FIFO pop on read ----
            if (rx_rd_i && (rx_cnt > 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // Transmit combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // default keep current values
        tx_state_n   = tx_state;
        tx_bit_cnt_n = tx_bit_cnt;
        tx_clk_cnt_n = tx_clk_cnt;
        tx_shift_reg_n = tx_shift_reg;

        case (tx_state)
            TX_IDLE: begin
                // txd_o idle high
                // Nothing else
            end
            TX_ACTIVE: begin
                // txd_o is driven below (outside of this block)
                if (tx_clk_cnt == 6'd63) begin
                    // finished one bit period
                    tx_clk_cnt_n = 6'd0;
                    if (tx_bit_cnt == 4'd9) begin
                        // frame finished
                        tx_state_n   = TX_IDLE;
                        tx_bit_cnt_n = 4'd0;
                    end else begin
                        tx_bit_cnt_n = tx_bit_cnt + 4'd1;
                    end
                end else begin
                    tx_clk_cnt_n = tx_clk_cnt + 6'd1;
                end
            end
            default: begin
                tx_state_n = TX_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------
    // Transmit output driver
    // ------------------------------------------------------------
    always_comb begin
        if (tx_state == TX_ACTIVE) begin
            case (tx_bit_cnt)
                4'd0:   txd_o = 1'b0;                         // start bit
                4'd1:   txd_o = tx_shift_reg[0];
                4'd2:   txd_o = tx_shift_reg[1];
                4'd3:   txd_o = tx_shift_reg[2];
                4'd4:   txd_o = tx_shift_reg[3];
                4'd5:   txd_o = tx_shift_reg[4];
                4'd6:   txd_o = tx_shift_reg[5];
                4'd7:   txd_o = tx_shift_reg[6];
                4'd8:   txd_o = tx_shift_reg[7];
                4'd9:   txd_o = 1'b1;                         // stop bit
                default: txd_o = 1'b1;
            endcase
        end else begin
            txd_o = 1'b1; // idle
        end
    end

    // ------------------------------------------------------------
    // Receive combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // defaults
        rx_state_n    = rx_state;
        rx_bit_cnt_n  = rx_bit_cnt;
        rx_clk_cnt_n  = rx_clk_cnt;
        rx_shift_reg_n = rx_shift_reg;

        case (rx_state)
            RX_IDLE: begin
                // Detect falling edge (start bit)
                if (rxd_sync[1] == 1'b1 && rxd_sync[0] == 1'b0) begin
                    // start waiting half‑bit before first sample
                    rx_state_n   = RX_WAIT_HALF;
                    rx_clk_cnt_n = 6'd31; // 32 cycles (0..31)
                end
            end
            RX_WAIT_HALF: begin
                if (rx_clk_cnt == 6'd0) begin
                    // Sample start bit (should be 0)
                    rx_bit_cnt_n = 4'd0; // start bit
                    rx_state_n   = RX_RECEIVING;
                    rx_clk_cnt_n = 6'd63; // full bit period for next bits
                end else begin
                    rx_clk_cnt_n = rx_clk_cnt - 6'd1;
                end
            end
            RX_RECEIVING: begin
                if (rx_clk_cnt == 6'd0) begin
                    // Sample current bit
                    if (rx_bit_cnt == 4'd0) begin
                        // start bit; ignore value
                    end else if (rx_bit_cnt >= 4'd1 && rx_bit_cnt <= 4'd8) begin
                        // data bits, LSB first
                        rx_shift_reg_n[rx_bit_cnt-4'd1] = rxd_sync[0];
                    end else if (rx_bit_cnt == 4'd9) begin
                        // stop bit, ignore
                    end

                    if (rx_bit_cnt == 4'd9) begin
                        // Byte fully received, attempt to write to FIFO
                        if (rx_cnt < 3'd4) begin
                            // store byte
                            // (store will be performed in sequential block after this combinational logic)
                        end
                        // Prepare for next frame
                        rx_state_n    = RX_IDLE;
                        rx_bit_cnt_n  = 4'd0;
                        rx_clk_cnt_n  = 6'd0;
                    end else begin
                        // advance to next bit
                        rx_bit_cnt_n = rx_bit_cnt + 4'd1;
                        rx_clk_cnt_n = 6'd63;
                    end
                end else begin
                    rx_clk_cnt_n = rx_clk_cnt - 6'd1;
                end
            end
            default: begin
                rx_state_n = RX_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------
    // Receive FIFO write (performed after a byte is fully received)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // already handled in reset block
        end else begin
            // Detect completion of a byte (transition to IDLE from RECEIVING after stop bit)
            if (rx_state == RX_RECEIVING && rx_state_n == RX_IDLE && rx_bit_cnt == 4'd9) begin
                if (rx_cnt < 3'd4) begin
                    rx_fifo[rx_wr_ptr] <= rx_shift_reg; // byte captured
                    rx_wr_ptr <= rx_wr_ptr + 2'd1;
                    rx_cnt    <= rx_cnt + 3'd1;
                end
                // else discard per spec
            end
        end
    end

    // ------------------------------------------------------------
    // Separate always_comb to drive the next-state registers
    // ------------------------------------------------------------
    always_comb begin
        // Nothing else required; next-state signals already computed above.
    end

endmodule
