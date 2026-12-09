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
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wptr, tx_rptr;
    logic [2:0] tx_cnt;                    // 0..4
    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wptr, rx_rptr;
    logic [2:0] rx_cnt;                    // 0..4
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_fifo_mem[rx_rptr];

    // ------------------------------------------------------------
    // CTS high‑counter (to allow start within 4 cycles after cts_i=1)
    // ------------------------------------------------------------
    logic [2:0] cts_high_cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            cts_high_cnt <= 3'd0;
        end else if (cts_i) begin
            if (cts_high_cnt != 3'd7) cts_high_cnt <= cts_high_cnt + 1'b1;
        end else begin
            cts_high_cnt <= 3'd0;
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE = 2'd0,
        TX_SEND = 2'd1
    } tx_state_t;
    tx_state_t tx_state;

    logic [7:0] tx_current_byte;
    logic [3:0] tx_bit_idx;          // 0..9
    logic [5:0] tx_bit_timer;       // 0..63

    // condition to start a new frame
    logic tx_start_allowed;
    assign tx_start_allowed = (cts_i == 1'b0) || (cts_high_cnt < 3'd4);

    // write enable logic
    logic tx_write_en;
    assign tx_write_en = tx_wr_i && !tx_full_o;

    // ------------------------------------------------------------
    // Transmit FIFO write / pop handling inside state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr     <= 2'd0;
            tx_rptr     <= 2'd0;
            tx_cnt      <= 3'd0;
            tx_state    <= TX_IDLE;
            txd_o       <= 1'b1;
            tx_current_byte <= 8'd0;
            tx_bit_idx  <= 4'd0;
            tx_bit_timer<= 6'd0;
        end else begin
            // ----- write side -----
            if (tx_write_en) begin
                tx_fifo_mem[tx_wptr] <= tx_data_i;
                tx_wptr <= tx_wptr + 1'b1;
                tx_cnt  <= tx_cnt + 1'b1;
            end

            // ----- state machine -----
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;                     // idle line
                    if ((tx_cnt != 3'd0) && tx_start_allowed) begin
                        // start new frame, pop FIFO
                        tx_current_byte <= tx_fifo_mem[tx_rptr];
                        tx_rptr <= tx_rptr + 1'b1;
                        tx_cnt  <= tx_cnt - 1'b1;

                        tx_bit_idx   <= 4'd0;          // start bit
                        tx_bit_timer <= 6'd0;
                        tx_state     <= TX_SEND;
                    end
                end
                TX_SEND: begin
                    // output current bit
                    unique case (tx_bit_idx)
                        4'd0:    txd_o <= 1'b0;                         // start
                        4'd1,4'd2,4'd3,4'd4,4'd5,4'd6,4'd7,4'd8:
                                 txd_o <= tx_current_byte[tx_bit_idx-1]; // data bits LSB first
                        4'd9:    txd_o <= 1'b1;                         // stop
                        default: txd_o <= 1'b1;
                    endcase

                    // bit timing
                    if (tx_bit_timer == 6'd63) begin
                        tx_bit_timer <= 6'd0;
                        if (tx_bit_idx == 4'd9) begin
                            tx_state <= TX_IDLE;                      // frame finished
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                        end
                    end else begin
                        tx_bit_timer <= tx_bit_timer + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive side – synchronizer for rxd_i
    // ------------------------------------------------------------
    logic rxd_sync0, rxd_sync1;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync0 <= 1'b1;
            rxd_sync1 <= 1'b1;
        end else begin
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;
        end
    end

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        RX_IDLE  = 3'd0,
        RX_START = 3'd1,
        RX_DATA  = 3'd2,
        RX_STOP  = 3'd3
    } rx_state_t;
    rx_state_t rx_state;

    logic [2:0] rx_bit_cnt;          // 0..7
    logic [5:0] rx_bit_timer;        // 0..63
    logic [7:0] rx_shift_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_bit_cnt    <= 3'd0;
            rx_bit_timer  <= 6'd0;
            rx_shift_reg  <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_sync1 == 1'b0) begin               // detect start edge
                        rx_state      <= RX_START;
                        rx_bit_timer  <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_bit_timer == 6'd31) begin           // sample middle of start bit
                        if (rxd_sync1 == 1'b0) begin
                            // valid start, move to data bits
                            rx_state      <= RX_DATA;
                            rx_bit_cnt    <= 3'd0;
                            rx_bit_timer  <= 6'd0;
                        end else begin
                            // false start, back to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_bit_timer == 6'd63) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_cnt] <= rxd_sync1;
                        rx_bit_timer <= 6'd0;
                        if (rx_bit_cnt == 3'd7) begin
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_cnt <= rx_bit_cnt + 1'b1;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_bit_timer == 6'd63) begin
                        // whole frame received, push to FIFO if not full
                        if (rx_cnt != 3'd4) begin
                            rx_fifo_mem[rx_wptr] <= rx_shift_reg;
                            rx_wptr <= rx_wptr + 1'b1;
                            rx_cnt  <= rx_cnt + 1'b1;
                        end
                        // ready for next frame
                        rx_state <= RX_IDLE;
                        rx_bit_timer <= 6'd0;
                    end else begin
                        rx_bit_timer <= rx_bit_timer + 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Host read from receive FIFO
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wptr <= 2'd0;
            rx_rptr <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            if (rx_rd_i && !rx_empty_o) begin
                rx_rptr <= rx_rptr + 1'b1;
                rx_cnt  <= rx_cnt - 1'b1;
            end
        end
    end

endmodule
