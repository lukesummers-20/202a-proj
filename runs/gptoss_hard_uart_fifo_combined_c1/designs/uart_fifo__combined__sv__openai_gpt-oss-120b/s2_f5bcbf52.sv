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
    // Transmit FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt; // 0‑4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else if (tx_wr_i && !tx_full_o) begin
            tx_fifo[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 2'd1;
            tx_cnt    <= tx_cnt + 3'd1;
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE = 2'd0,
        TX_BUSY = 2'd1
    } tx_state_t;

    tx_state_t   tx_state;
    logic [3:0]  tx_bit_cnt;   // 0‑9 (10 bits per frame)
    logic [5:0]  tx_baud_cnt;   // 0‑63
    logic [7:0]  tx_shift_reg;
    logic        tx_start_req;  // asserted when we can start a new frame

    // Request to start when FIFO not empty, not busy and CTS low
    assign tx_start_req = (tx_cnt != 0) && (cts_i == 1'b0) && (tx_state == TX_IDLE);

    // Start a frame
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state    <= TX_IDLE;
            tx_bit_cnt  <= 4'd0;
            tx_baud_cnt <= 6'd0;
            tx_shift_reg<= 8'd0;
            txd_o       <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_start_req) begin
                        // pop byte from FIFO
                        tx_shift_reg <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;
                        // initialise counters
                        tx_state    <= TX_BUSY;
                        tx_bit_cnt  <= 4'd0;   // start bit
                        tx_baud_cnt <= 6'd0;
                    end
                end
                TX_BUSY: begin
                    // output current bit
                    case (tx_bit_cnt)
                        4'd0:   txd_o <= 1'b0;                                 // start
                        4'd1:   txd_o <= tx_shift_reg[0];
                        4'd2:   txd_o <= tx_shift_reg[1];
                        4'd3:   txd_o <= tx_shift_reg[2];
                        4'd4:   txd_o <= tx_shift_reg[3];
                        4'd5:   txd_o <= tx_shift_reg[4];
                        4'd6:   txd_o <= tx_shift_reg[5];
                        4'd7:   txd_o <= tx_shift_reg[6];
                        4'd8:   txd_o <= tx_shift_reg[7];
                        4'd9:   txd_o <= 1'b1;                                 // stop
                        default: txd_o <= 1'b1;
                    endcase

                    // baud counter
                    if (tx_baud_cnt == 6'd63) begin
                        tx_baud_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            tx_state   <= TX_IDLE;
                            tx_bit_cnt <= 4'd0;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 4'd1;
                        end
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 6'd1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO status
    // ------------------------------------------------------------
    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Receive synchronizer for rxd_i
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
    // falling edge detection (idle high -> start bit low)
    wire rxd_fall = rxd_sync_1 && !rxd_sync_0;

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt; // 0‑4

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        RX_IDLE   = 3'd0,
        RX_START  = 3'd1, // waiting middle of start bit
        RX_DATA   = 3'd2,
        RX_STOP   = 3'd3,
        RX_WAIT   = 3'd4   // waiting for next start
    } rx_state_t;

    rx_state_t   rx_state;
    logic [2:0]  rx_bit_idx;   // 0‑7
    logic [5:0]  rx_baud_cnt;  // 0‑63 (sample at 31)

    logic [7:0]  rx_shift_reg;

    // Receive logic
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_baud_cnt <= 6'd0;
            rx_bit_idx  <= 3'd0;
            rx_shift_reg<= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_fall) begin
                        // start bit detected, align to middle
                        rx_state    <= RX_START;
                        rx_baud_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_baud_cnt == 6'd31) begin
                        // sample start bit (should be 0)
                        if (!rxd_sync_1) begin
                            // good start, move to data
                            rx_state    <= RX_DATA;
                            rx_bit_idx  <= 3'd0;
                            rx_baud_cnt <= 6'd0;
                        end else begin
                            // false start, go back to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_1;
                        rx_baud_cnt <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 3'd1;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // end of stop bit, push to FIFO if not full
                        if (rx_cnt != 3'd4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // regardless of stop value, go back to idle
                        rx_state    <= RX_IDLE;
                        rx_baud_cnt <= 6'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO status outputs
    // ------------------------------------------------------------
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Read side of receive FIFO
    // ------------------------------------------------------------
    // remove oldest byte when host reads
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            // count already cleared by reset above
        end else if (rx_rd_i && !rx_empty_o) begin
            rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_cnt    <= rx_cnt - 3'd1;
        end
    end

    // Output data (combinational from head pointer)
    assign rx_data_o = rx_fifo[rx_rd_ptr];

    // ------------------------------------------------------------
    // End of module
    // ------------------------------------------------------------
endmodule
