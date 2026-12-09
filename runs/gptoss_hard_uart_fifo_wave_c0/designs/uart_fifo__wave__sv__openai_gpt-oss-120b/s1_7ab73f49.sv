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
    // --------------------------------------------------------------
    // Transmit FIFO (4‑byte)
    // --------------------------------------------------------------
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                 // 0‑4
    logic [7:0] tx_fifo [0:3];

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    // --------------------------------------------------------------
    // Transmit state machine
    // --------------------------------------------------------------
    typedef enum logic [1:0] {TX_IDLE, TX_ACTIVE} tx_state_t;
    tx_state_t   tx_state;
    logic [5:0]  tx_tick_cnt;          // 0‑63
    logic [3:0]  tx_bit_cnt;           // 0‑9 (start, 8 data, stop)
    logic [7:0]  tx_shift_reg;
    logic        tx_active;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state     <= TX_IDLE;
            txd_o        <= 1'b1;
            tx_tick_cnt  <= 6'd0;
            tx_bit_cnt   <= 4'd0;
            tx_shift_reg <= 8'd0;
            tx_active    <= 1'b0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    // idle line
                    txd_o <= 1'b1;
                    if (tx_cnt != 3'd0 && !cts_i) begin
                        // start a new frame
                        tx_state      <= TX_ACTIVE;
                        tx_active     <= 1'b1;
                        tx_bit_cnt    <= 4'd0;           // start bit
                        tx_tick_cnt   <= 6'd0;           // will count this cycle as first tick
                        tx_shift_reg  <= tx_fifo[tx_rd_ptr];
                        // dequeue byte
                        tx_rd_ptr <= tx_rd_ptr + 2'd1;
                        tx_cnt    <= tx_cnt - 3'd1;
                        txd_o     <= 1'b0;               // start bit
                    end
                end
                TX_ACTIVE: begin
                    if (tx_tick_cnt == 6'd63) begin
                        // end of current bit, move to next
                        if (tx_bit_cnt == 4'd9) begin
                            // stop bit finished
                            tx_state   <= TX_IDLE;
                            tx_active  <= 1'b0;
                            txd_o      <= 1'b1;       // idle
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 4'd1;
                            // set line for next bit
                            case (tx_bit_cnt + 4'd1)
                                4'd0: txd_o <= 1'b0;                     // start (never reached here)
                                4'd1: txd_o <= tx_shift_reg[0];
                                4'd2: txd_o <= tx_shift_reg[1];
                                4'd3: txd_o <= tx_shift_reg[2];
                                4'd4: txd_o <= tx_shift_reg[3];
                                4'd5: txd_o <= tx_shift_reg[4];
                                4'd6: txd_o <= tx_shift_reg[5];
                                4'd7: txd_o <= tx_shift_reg[6];
                                4'd8: txd_o <= tx_shift_reg[7];
                                4'd9: txd_o <= 1'b1;                     // stop bit
                                default: txd_o <= 1'b1;
                            endcase
                        end
                        tx_tick_cnt <= 6'd0;
                    end else begin
                        tx_tick_cnt <= tx_tick_cnt + 6'd1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    // --------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // --------------------------------------------------------------
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                 // 0‑4
    logic [7:0] rx_fifo [0:3];

    // read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else begin
            if (rx_rd_i && !rx_empty_o) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_fifo[rx_rd_ptr];

    // --------------------------------------------------------------
    // Receive state machine (fixed 64‑clk bit period)
    // --------------------------------------------------------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t   rx_state;
    logic [5:0] rx_tick_cnt;        // 0‑63
    logic [2:0] rx_bit_cnt;        // 0‑7
    logic [7:0] rx_shift_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_tick_cnt   <= 6'd0;
            rx_bit_cnt    <= 3'd0;
            rx_shift_reg  <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_i == 1'b0) begin
                        // start bit detected
                        rx_state    <= RX_START;
                        rx_tick_cnt <= 6'd32; // half‑bit for confirmation
                    end
                end
                RX_START: begin
                    if (rx_tick_cnt == 6'd0) begin
                        // sample start bit
                        if (rxd_i == 1'b0) begin
                            // valid start, begin data bits
                            rx_bit_cnt  <= 3'd0;
                            rx_tick_cnt <= 6'd64;
                            rx_state    <= RX_DATA;
                        end else begin
                            // false start, return to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_tick_cnt <= rx_tick_cnt - 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_tick_cnt == 6'd0) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_cnt] <= rxd_i;
                        if (rx_bit_cnt == 3'd7) begin
                            // all data bits sampled, move to stop
                            rx_tick_cnt <= 6'd64;
                            rx_state    <= RX_STOP;
                        end else begin
                            rx_bit_cnt  <= rx_bit_cnt + 3'd1;
                            rx_tick_cnt <= 6'd64;
                        end
                    end else begin
                        rx_tick_cnt <= rx_tick_cnt - 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_tick_cnt == 6'd0) begin
                        // sample stop bit (ignored)
                        // push byte if FIFO not full
                        if (rx_cnt < 3'd4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // regardless, go back to idle
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_tick_cnt <= rx_tick_cnt - 6'd1;
                    end
                end
                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase
        end
    end

endmodule
