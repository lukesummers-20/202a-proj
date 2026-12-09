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
    //=========================================================
    // Types
    //=========================================================
    typedef enum logic [2:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    //=========================================================
    // Transmit FIFO (depth 4)
    //=========================================================
    logic [7:0]               tx_fifo_mem [0:3];
    logic [1:0]               tx_wr_ptr;
    logic [1:0]               tx_rd_ptr;
    logic [2:0]               tx_cnt; // 0..4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_wr_i && (tx_cnt != 3'd4)) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end
        end
    end

    //=========================================================
    // Transmit State Machine
    //=========================================================
    tx_state_t                tx_state;
    logic [5:0]               tx_bit_timer;   // 0..63
    logic [2:0]               tx_bit_idx;     // 0..7 for data bits
    logic [7:0]               tx_shift_reg;
    logic [3:0]               cts_high_cnt;   // counts cycles cts_i == 1

    // cts high counter (max 4 needed)
    always_ff @(posedge clk) begin
        if (rst) begin
            cts_high_cnt <= 4'd0;
        end else begin
            if (cts_i) begin
                if (cts_high_cnt != 4'd15) cts_high_cnt <= cts_high_cnt + 4'd1;
            end else begin
                cts_high_cnt <= 4'd0;
            end
        end
    end

    // Transmitter state & output
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_bit_timer  <= 6'd0;
            tx_bit_idx    <= 3'd0;
            tx_shift_reg  <= 8'd0;
            txd_o         <= 1'b1;
        end else begin
            // default output when idle
            if (tx_state == TX_IDLE) txd_o <= 1'b1;

            case (tx_state)
                TX_IDLE: begin
                    // start condition
                    if ((tx_cnt != 3'd0) &&
                        ( (!cts_i) || (cts_i && cts_high_cnt < 4'd4) )) begin
                        // pop FIFO
                        tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;

                        // start frame
                        tx_state     <= TX_START;
                        tx_bit_timer <= 6'd0;
                        txd_o        <= 1'b0; // start bit
                    end
                end

                TX_START: begin
                    if (tx_bit_timer == 6'd63) begin
                        tx_bit_timer <= 6'd0;
                        tx_state     <= TX_DATA;
                        tx_bit_idx   <= 3'd0;
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 6'd1;
                    end
                end

                TX_DATA: begin
                    // drive current data bit
                    txd_o <= tx_shift_reg[0];
                    if (tx_bit_timer == 6'd63) begin
                        tx_bit_timer <= 6'd0;
                        // shift right
                        tx_shift_reg <= {1'b0, tx_shift_reg[7:1]};
                        if (tx_bit_idx == 3'd7) begin
                            tx_state   <= TX_STOP;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 3'd1;
                        end
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 6'd1;
                    end
                end

                TX_STOP: begin
                    txd_o <= 1'b1; // stop bit (idle level)
                    if (tx_bit_timer == 6'd63) begin
                        tx_bit_timer <= 6'd0;
                        tx_state     <= TX_IDLE;
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 6'd1;
                    end
                end

                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // transmit FIFO full flag
    assign tx_full_o = (tx_cnt == 3'd4);

    //=========================================================
    // Receive FIFO (depth 4)
    //=========================================================
    logic [7:0]               rx_fifo_mem [0:3];
    logic [1:0]               rx_wr_ptr;
    logic [1:0]               rx_rd_ptr;
    logic [2:0]               rx_cnt; // 0..4

    // Host read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else begin
            if (rx_rd_i && (rx_cnt != 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    //=========================================================
    // Receiver State Machine
    //=========================================================
    rx_state_t                rx_state;
    logic [5:0]               rx_bit_timer;
    logic [2:0]               rx_bit_idx;
    logic [7:0]               rx_shift_reg;
    logic                     rxd_sync_0, rxd_sync_1; // simple synchronizer
    logic                     rxd_prev;

    // Synchronize rxd_i (avoid metastability)
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
        end
    end

    // Receiver state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_bit_timer  <= 6'd0;
            rx_bit_idx    <= 3'd0;
            rx_shift_reg  <= 8'd0;
            rxd_prev      <= 1'b1;
        end else begin
            rxd_prev <= rxd_sync_1; // capture previous synchronized value

            case (rx_state)
                RX_IDLE: begin
                    // detect falling edge (start bit)
                    if (rxd_prev == 1'b1 && rxd_sync_1 == 1'b0) begin
                        rx_state     <= RX_START;
                        // wait half bit to sample middle of start
                        rx_bit_timer <= 6'd31;
                    end
                end

                RX_START: begin
                    if (rx_bit_timer == 6'd0) begin
                        // sample start bit (should be 0)
                        // regardless, move to data
                        rx_state     <= RX_DATA;
                        rx_bit_idx   <= 3'd0;
                        rx_shift_reg <= 8'd0;
                        rx_bit_timer <= 6'd63; // full bit for first data bit
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 6'd1;
                    end
                end

                RX_DATA: begin
                    if (rx_bit_timer == 6'd0) begin
                        // sample data bit (LSB first)
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_1;
                        if (rx_bit_idx == 3'd7) begin
                            // All data bits received, go to stop
                            rx_state     <= RX_STOP;
                            rx_bit_timer <= 6'd63;
                        end else begin
                            rx_bit_idx   <= rx_bit_idx + 3'd1;
                            rx_bit_timer <= 6'd63;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 6'd1;
                    end
                end

                RX_STOP: begin
                    if (rx_bit_timer == 6'd0) begin
                        // stop bit sampled (ignored, spec leaves behavior unspecified if 0)
                        // push received byte into FIFO if not full
                        if (rx_cnt != 3'd4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // Return to idle
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 6'd1;
                    end
                end

                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    //=========================================================
    // Output assignments
    //=========================================================
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    // Provide oldest byte on rx_data_o when not empty
    always_comb begin
        if (rx_cnt != 3'd0)
            rx_data_o = rx_fifo_mem[rx_rd_ptr];
        else
            rx_data_o = 8'h00; // unspecified, set to 0
    end

endmodule
