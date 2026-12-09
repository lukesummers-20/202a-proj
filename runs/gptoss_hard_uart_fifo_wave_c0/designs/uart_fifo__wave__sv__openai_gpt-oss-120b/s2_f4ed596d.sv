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
    typedef enum logic [2:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    logic [7:0]            tx_fifo   [3:0];
    logic [1:0]            tx_wr_ptr, tx_rd_ptr;
    logic [2:0]            tx_cnt;                // 0..4
    tx_state_t             tx_state;
    logic [5:0]            tx_bit_cnt;            // 0..63
    logic [2:0]            tx_bit_idx;            // 0..7
    logic [7:0]            tx_shift_reg;

    // TX FIFO write
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_wr_i && (tx_cnt < 4)) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end
        end
    end

    // Transmit state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            txd_o         <= 1'b1;
            tx_bit_cnt    <= 6'd0;
            tx_bit_idx    <= 3'd0;
            tx_shift_reg  <= 8'd0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (!cts_i && (tx_cnt > 0)) begin
                        // pop byte from FIFO and start start bit
                        tx_shift_reg <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1; // byte leaves FIFO now
                        tx_state     <= TX_START;
                        tx_bit_cnt   <= 6'd0;
                        txd_o        <= 1'b0;          // start bit
                    end
                end
                TX_START: begin
                    if (tx_bit_cnt == 6'd63) begin
                        tx_state    <= TX_DATA;
                        tx_bit_cnt  <= 6'd0;
                        tx_bit_idx  <= 3'd0;
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 6'd1;
                    end
                end
                TX_DATA: begin
                    // output current data bit
                    txd_o <= tx_shift_reg[tx_bit_idx];
                    if (tx_bit_cnt == 6'd63) begin
                        tx_bit_cnt <= 6'd0;
                        if (tx_bit_idx == 3'd7) begin
                            tx_state   <= TX_STOP;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 3'd1;
                        end
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 6'd1;
                    end
                end
                TX_STOP: begin
                    txd_o <= 1'b1; // stop bit
                    if (tx_bit_cnt == 6'd63) begin
                        tx_state   <= TX_IDLE;
                        tx_bit_cnt <= 6'd0;
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 6'd1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    // tx_full_o registered (one cycle after FIFO count changes)
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_full_o <= 1'b0;
        end else begin
            tx_full_o <= (tx_cnt == 4);
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START_WAIT, // wait half‑bit after detecting start edge
        RX_DATA,
        RX_STOP
    } rx_state_t;

    logic [7:0]            rx_fifo   [3:0];
    logic [1:0]            rx_wr_ptr, rx_rd_ptr;
    logic [2:0]            rx_cnt;                // 0..4
    rx_state_t             rx_state;
    logic [6:0]            rx_bit_cnt;            // up to 127 for half‑bit timing
    logic [2:0]            rx_bit_idx;            // 0..7
    logic [7:0]            rx_shift_reg;

    // Synchronize rxd_i to clk domain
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

    // Receive state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state     <= RX_IDLE;
            rx_bit_cnt   <= 7'd0;
            rx_bit_idx   <= 3'd0;
            rx_shift_reg <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    // detect falling edge (idle high -> start)
                    if (rxd_sync_1 && !rxd_sync_0) begin
                        rx_state   <= RX_START_WAIT;
                        rx_bit_cnt <= 7'd0; // start counting half‑bit
                    end
                end
                RX_START_WAIT: begin
                    if (rx_bit_cnt == 7'd31) begin
                        // half‑bit elapsed, move to data sampling
                        rx_state   <= RX_DATA;
                        rx_bit_cnt <= 7'd0;
                        rx_bit_idx <= 3'd0;
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 7'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_bit_cnt == 7'd63) begin
                        // sample data bit in the middle of the bit period
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_1;
                        rx_bit_cnt <= 7'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 3'd1;
                        end
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 7'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_bit_cnt == 7'd63) begin
                        // stop bit done, push to FIFO if not full
                        if (rx_cnt < 4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // regardless of FIFO capacity, return to idle
                        rx_state   <= RX_IDLE;
                        rx_bit_cnt <= 7'd0;
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 7'd1;
                    end
                end
                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase
        end
    end

    // Read side of receive FIFO
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            // rx_cnt cleared by reset above
        end else begin
            if (rx_rd_i && (rx_cnt > 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    // Drive output data (combinational from FIFO read pointer)
    assign rx_data_o = (rx_cnt != 0) ? rx_fifo[rx_rd_ptr] : 8'd0; // unspecified when empty

    // Empty / Full status (registered)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_empty_o <= 1'b1;
            rts_o      <= 1'b0;
        end else begin
            rx_empty_o <= (rx_cnt == 0);
            rts_o      <= (rx_cnt == 4);
        end
    end

endmodule
