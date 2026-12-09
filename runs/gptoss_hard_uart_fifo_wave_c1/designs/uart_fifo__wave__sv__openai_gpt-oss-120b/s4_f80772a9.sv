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
    logic [7:0] tx_fifo [3:0];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                // 0..4

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE = 2'd0,
        TX_BUSY = 2'd1
    } tx_state_t;
    tx_state_t   tx_state;
    logic [3:0] tx_bit_idx;           // 0..9  (0=start, 1..8=data, 9=stop)
    logic [5:0] tx_bit_timer;        // 0..63
    logic [7:0] tx_shift_reg;        // current byte being transmitted
    logic       txd_reg;              // output register
    logic [7:0] tx_start_counter;    // 0..255, 8'hFF = inactive

    // ------------------------------------------------------------
    // Receive synchronizer and FIFO (depth 4)
    // ------------------------------------------------------------
    logic        rxd_sync0, rxd_sync1;
    logic        rxd_prev;

    logic [7:0] rx_fifo [3:0];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;               // 0..4

    typedef enum logic {
        RX_IDLE   = 1'b0,
        RX_ACTIVE = 1'b1
    } rx_state_t;
    rx_state_t   rx_state;
    logic [5:0]  rx_clk_cnt;          // 0..63
    logic [3:0]  rx_bit_idx;          // 0..9
    logic [7:0]  rx_shift_reg;        // assembling received byte

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO
            tx_wr_ptr       <= 2'd0;
            tx_rd_ptr       <= 2'd0;
            tx_cnt          <= 3'd0;
            // State machine
            tx_state        <= TX_IDLE;
            tx_bit_idx      <= 4'd0;
            tx_bit_timer    <= 6'd0;
            tx_shift_reg    <= 8'd0;
            txd_reg         <= 1'b1;            // idle line
            tx_start_counter<= 8'hFF;
        end else begin
            // ----------------------------------------------------
            // FIFO write
            // ----------------------------------------------------
            if (tx_wr_i && tx_cnt < 4) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr           <= tx_wr_ptr + 1'b1;
                tx_cnt              <= tx_cnt + 1'b1;
            end

            // ----------------------------------------------------
            // Transmit state machine
            // ----------------------------------------------------
            // Default idle output
            if (tx_state == TX_IDLE) txd_reg <= 1'b1;

            case (tx_state)
                TX_IDLE: begin
                    // eligibility for starting a frame
                    if (tx_cnt > 0 && !cts_i) begin
                        if (tx_start_counter == 8'hFF) begin
                            // start counting (max 256 cycles)
                            tx_start_counter <= 8'd255;
                        end else if (tx_start_counter == 0) begin
                            // start frame now
                            tx_shift_reg      <= tx_fifo[tx_rd_ptr];
                            tx_rd_ptr         <= tx_rd_ptr + 1'b1;
                            tx_cnt            <= tx_cnt - 1'b1;
                            tx_state          <= TX_BUSY;
                            tx_bit_idx        <= 4'd0;
                            tx_bit_timer      <= 6'd0;
                            tx_start_counter  <= 8'hFF; // reset counter
                        end else begin
                            tx_start_counter <= tx_start_counter - 1'b1;
                        end
                    end else begin
                        // not eligible – reset counter
                        tx_start_counter <= 8'hFF;
                    end
                end

                TX_BUSY: begin
                    // drive output according to current bit
                    case (tx_bit_idx)
                        4'd0:   txd_reg <= 1'b0;                 // start
                        4'd9:   txd_reg <= 1'b1;                 // stop
                        default: txd_reg <= tx_shift_reg[tx_bit_idx-1]; // data bits
                    endcase

                    if (tx_bit_timer == 6'd63) begin
                        // advance to next bit
                        tx_bit_timer <= 6'd0;
                        if (tx_bit_idx == 4'd9) begin
                            // frame finished
                            tx_state <= TX_IDLE;
                            txd_reg  <= 1'b1;
                            // start counter may be re‑initialised on next idle cycle
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                        end
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 1'b1;
                    end
                end
            endcase
        end
    end

    assign txd_o     = txd_reg;
    assign tx_full_o = (tx_cnt == 4);

    // ------------------------------------------------------------
    // Receive synchronizer
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync0 <= 1'b1;
            rxd_sync1 <= 1'b1;
            rxd_prev  <= 1'b1;
        end else begin
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;
            rxd_prev  <= rxd_sync1;
        end
    end

    // ------------------------------------------------------------
    // Receive state machine and FIFO
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
            // State
            rx_state      <= RX_IDLE;
            rx_clk_cnt    <= 6'd0;
            rx_bit_idx    <= 4'd0;
            rx_shift_reg  <= 8'd0;
        end else begin
            // ------------------------------------------------
            // Receive FSM
            // ------------------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    // detect falling edge of the synchronized line
                    if (rxd_sync1 == 1'b0 && rxd_prev == 1'b1) begin
                        // start bit detected
                        rx_state   <= RX_ACTIVE;
                        rx_clk_cnt <= 6'd31;   // wait half‑period before sampling start bit
                        rx_bit_idx <= 4'd0;
                    end
                end

                RX_ACTIVE: begin
                    if (rx_clk_cnt == 6'd0) begin
                        // Sample current bit
                        if (rx_bit_idx == 4'd0) begin
                            // start bit (expected 0) – ignore
                        end else if (rx_bit_idx >= 4'd1 && rx_bit_idx <= 4'd8) begin
                            // data bits LSB first
                            rx_shift_reg[rx_bit_idx-1] <= rxd_sync1;
                        end else if (rx_bit_idx == 4'd9) begin
                            // stop bit – frame complete; push byte if space
                            if (rx_cnt < 4) begin
                                rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr           <= rx_wr_ptr + 1'b1;
                                rx_cnt              <= rx_cnt + 1'b1;
                            end
                            // return to idle after stop bit
                            rx_state <= RX_IDLE;
                        end

                        // Prepare counter for next bit (unless we just finished)
                        if (rx_bit_idx != 4'd9) begin
                            rx_clk_cnt <= 6'd63;   // full bit period for next bits
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt - 1'b1;
                    end
                end
            endcase

            // ------------------------------------------------
            // Receive FIFO read side
            // ------------------------------------------------
            if (rx_rd_i && rx_cnt > 0) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments for receive side
    // ------------------------------------------------------------
    assign rx_data_o   = (rx_cnt > 0) ? rx_fifo[rx_rd_ptr] : 8'b0;
    assign rx_empty_o  = (rx_cnt == 0);
    assign rts_o       = (rx_cnt == 4);

endmodule
