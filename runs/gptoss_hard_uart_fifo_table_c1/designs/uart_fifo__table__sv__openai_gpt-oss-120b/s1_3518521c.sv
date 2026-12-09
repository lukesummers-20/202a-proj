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
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                 // 0..4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end
        end
    end

    assign tx_full_o = (tx_cnt == 4);

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] { TX_IDLE, TX_TRANSMIT } tx_state_t;
    tx_state_t   tx_state;
    logic [5:0]   tx_bit_clk_cnt;   // 0..63
    logic [3:0]   tx_bit_idx;       // 0..9 (10 bits total)
    logic [7:0]   tx_shift_reg;     // byte being transmitted

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state       <= TX_IDLE;
            txd_o          <= 1'b1;
            tx_bit_clk_cnt <= 6'd0;
            tx_bit_idx     <= 4'd0;
            tx_shift_reg   <= 8'd0;
            tx_rd_ptr      <= 2'd0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    // start a new frame if allowed
                    if (!cts_i && (tx_cnt != 0)) begin
                        // dequeue byte
                        tx_shift_reg   <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr      <= tx_rd_ptr + 2'd1;
                        tx_cnt         <= tx_cnt - 3'd1;
                        // initialise transmission
                        tx_state       <= TX_TRANSMIT;
                        tx_bit_idx     <= 4'd0;      // start bit
                        tx_bit_clk_cnt <= 6'd0;
                    end
                end
                TX_TRANSMIT: begin
                    // output current bit
                    case (tx_bit_idx)
                        4'd0:   txd_o <= 1'b0;                         // start
                        4'd1:   txd_o <= tx_shift_reg[0];               // bit0 LSB
                        4'd2:   txd_o <= tx_shift_reg[1];
                        4'd3:   txd_o <= tx_shift_reg[2];
                        4'd4:   txd_o <= tx_shift_reg[3];
                        4'd5:   txd_o <= tx_shift_reg[4];
                        4'd6:   txd_o <= tx_shift_reg[5];
                        4'd7:   txd_o <= tx_shift_reg[6];
                        4'd8:   txd_o <= tx_shift_reg[7];               // bit7 MSB
                        4'd9:   txd_o <= 1'b1;                         // stop
                        default: txd_o <= 1'b1;
                    endcase

                    // count clocks for current bit
                    if (tx_bit_clk_cnt == 6'd63) begin
                        tx_bit_clk_cnt <= 6'd0;
                        if (tx_bit_idx == 4'd9) begin
                            // frame finished
                            tx_state   <= TX_IDLE;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 4'd1;
                        end
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 6'd1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive synchronizer
    // ------------------------------------------------------------
    logic [1:0] rxd_sync;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
        end else begin
            rxd_sync <= {rxd_sync[0], rxd_i};
        end
    end

    // Detect falling edge (start bit)
    logic start_edge;
    assign start_edge = rxd_sync[1] && !rxd_sync[0];

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                 // 0..4

    assign rx_empty_o = (rx_cnt == 0);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];
    assign rts_o      = (rx_cnt == 4);

    // Read side (removing oldest byte)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else begin
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] { RX_IDLE, RX_START, RX_DATA, RX_STOP } rx_state_t;
    rx_state_t   rx_state;
    logic [5:0]  rx_bit_clk_cnt;   // 0..63 within a bit
    logic [2:0]  rx_bit_idx;       // 0..7 for data bits
    logic [7:0]  rx_shift_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state        <= RX_IDLE;
            rx_bit_clk_cnt  <= 6'd0;
            rx_bit_idx      <= 3'd0;
            rx_shift_reg    <= 8'd0;
            rx_wr_ptr       <= 2'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        // start counting half‑bit to sample start bit centre
                        rx_state       <= RX_START;
                        rx_bit_clk_cnt <= 6'd0;
                    end
                end

                RX_START: begin
                    if (rx_bit_clk_cnt == 6'd31) begin
                        // sample start bit (should be 0)
                        if (!rxd_sync[1]) begin
                            // valid start, move to data bits
                            rx_state       <= RX_DATA;
                            rx_bit_idx     <= 3'd0;
                            rx_bit_clk_cnt <= 6'd0;
                        end else begin
                            // false start, return to idle
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 6'd1;
                    end
                end

                RX_DATA: begin
                    if (rx_bit_clk_cnt == 6'd63) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync[1];
                        if (rx_bit_idx == 3'd7) begin
                            // last data bit captured, move to stop
                            rx_state       <= RX_STOP;
                        end
                        rx_bit_idx     <= rx_bit_idx + 3'd1;
                        rx_bit_clk_cnt <= 6'd0;
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 6'd1;
                    end
                end

                RX_STOP: begin
                    if (rx_bit_clk_cnt == 6'd63) begin
                        // stop bit sampled (ignored)
                        // store byte if FIFO not full
                        if (rx_cnt < 4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr               <= rx_wr_ptr + 2'd1;
                            rx_cnt                  <= rx_cnt + 3'd1;
                        end
                        // Return to idle, ready for next frame
                        rx_state       <= RX_IDLE;
                        rx_bit_clk_cnt <= 6'd0;
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 6'd1;
                    end
                end

                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase
        end
    end

endmodule
