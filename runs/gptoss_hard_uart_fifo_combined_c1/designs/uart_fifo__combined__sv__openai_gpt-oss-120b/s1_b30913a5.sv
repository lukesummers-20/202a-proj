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
    logic [7:0]    tx_fifo   [0:3];
    logic [1:0]    tx_wr_ptr, tx_rd_ptr;
    logic [2:0]    tx_cnt;                     // 0..4

    // Transmit state machine
    typedef enum logic [1:0] { TX_IDLE, TX_ACTIVE } tx_state_t;
    tx_state_t      tx_state;
    logic [3:0]    tx_bit_cnt;                // 0..9
    logic [5:0]    tx_clk_cnt;                // 0..63
    logic [7:0]    tx_shift;

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0]    rx_fifo   [0:3];
    logic [1:0]    rx_wr_ptr, rx_rd_ptr;
    logic [2:0]    rx_cnt;                     // 0..4

    // Receive state machine
    typedef enum logic [1:0] { RX_IDLE, RX_START, RX_DATA, RX_STOP } rx_state_t;
    rx_state_t    rx_state;
    logic [5:0]   rx_clk_cnt;                // 0..63
    logic [2:0]   rx_bit_idx;                // 0..7
    logic [7:0]  rx_shift;

    // ------------------------------------------------------------
    // Transmit Logic
    // ------------------------------------------------------------
    // combinational drive of txd_o
    always_comb begin
        if (tx_state == TX_IDLE) begin
            txd_o = 1'b1;
        end else begin
            case (tx_bit_cnt)
                4'd0 : txd_o = 1'b0;                     // start
                4'd1 : txd_o = tx_shift[0];
                4'd2 : txd_o = tx_shift[1];
                4'd3 : txd_o = tx_shift[2];
                4'd4 : txd_o = tx_shift[3];
                4'd5 : txd_o = tx_shift[4];
                4'd6 : txd_o = tx_shift[5];
                4'd7 : txd_o = tx_shift[6];
                4'd8 : txd_o = tx_shift[7];
                4'd9 : txd_o = 1'b1;                     // stop
                default : txd_o = 1'b1;
            endcase
        end
    end

    // sequential transmit handling
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr   <= 2'd0;
            tx_rd_ptr   <= 2'd0;
            tx_cnt      <= 3'd0;
            tx_state    <= TX_IDLE;
            tx_bit_cnt  <= 4'd0;
            tx_clk_cnt  <= 6'd0;
            tx_shift    <= 8'd0;
        end else begin
            // write into FIFO
            if (tx_wr_i) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end

            // transmit state machine
            case (tx_state)
                TX_IDLE: begin
                    if ((cts_i == 1'b0) && (tx_cnt != 3'd0)) begin
                        // start new frame
                        tx_shift   <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr <= tx_rd_ptr + 2'd1;
                        tx_cnt    <= tx_cnt - 3'd1;          // byte removed from FIFO
                        tx_state  <= TX_ACTIVE;
                        tx_bit_cnt<= 4'd0;
                        tx_clk_cnt<= 6'd0;
                    end
                end
                TX_ACTIVE: begin
                    // advance bit timing
                    if (tx_clk_cnt == 6'd63) begin
                        tx_clk_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            // frame finished
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 4'd1;
                        end
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive Logic
    // ------------------------------------------------------------
    // sequential receive handling
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_clk_cnt  <= 6'd0;
            rx_bit_idx  <= 3'd0;
            rx_shift    <= 8'd0;
            rx_wr_ptr   <= 2'd0;
            rx_rd_ptr   <= 2'd0;
            rx_cnt      <= 3'd0;
        end else begin
            // Host read operation
            if (rx_rd_i && (rx_cnt != 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end

            // Receiver state machine
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_i == 1'b0) begin          // start bit detection
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd31) begin     // middle of start bit
                        // start bit sampled (should be 0)
                        rx_state   <= RX_DATA;
                        rx_bit_idx <= 3'd0;
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // sample data bit
                        rx_shift[rx_bit_idx] <= rxd_i;
                        rx_bit_idx <= rx_bit_idx + 3'd1;
                        rx_clk_cnt <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // stop bit sampled (should be 1)
                        // store byte if FIFO not full
                        if (rx_cnt < 3'd4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // else discard
                        rx_state   <= RX_IDLE;
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    always_comb begin
        tx_full_o   = (tx_cnt == 3'd4);
        rx_empty_o  = (rx_cnt == 3'd0);
        rts_o       = (rx_cnt == 3'd4);       // may be delayed up to a few cycles
        rx_data_o   = rx_fifo[rx_rd_ptr];    // undefined when empty (acceptable)
    end

endmodule
