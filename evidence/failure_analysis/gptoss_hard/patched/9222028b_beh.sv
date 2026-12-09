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
    typedef enum logic [1:0] { TX_IDLE, TX_START, TX_DATA, TX_STOP } tx_state_t;
    typedef enum logic [1:0] { RX_IDLE, RX_START, RX_DATA, RX_STOP } rx_state_t;

    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int ADDR_W     = 2; // log2(FIFO_DEPTH)

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]            tx_fifo_mem [FIFO_DEPTH];
    logic [ADDR_W-1:0]     tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]            rx_fifo_mem [FIFO_DEPTH];
    logic [ADDR_W-1:0]     rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmitter
    // ------------------------------------------------------------
    tx_state_t              tx_state;
    logic [5:0]            tx_clk_cnt;   // 0..63
    logic [2:0]            tx_bit_idx;   // 0..7
    logic [7:0]            tx_shift_reg;

    // ------------------------------------------------------------
    // Receiver
    // ------------------------------------------------------------
    // Synchroniser for async rxd_i
    logic rxd_sync0, rxd_sync1;
    rx_state_t              rx_state;
    logic [5:0]            rx_clk_cnt;   // 0..63
    logic [2:0]            rx_bit_idx;   // 0..7
    logic [7:0]            rx_shift_reg;

    // ------------------------------------------------------------
    // Reset and FIFO write logic (TX)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFOs
            tx_wr_ptr   <= '0;
            tx_rd_ptr   <= '0;
            tx_cnt      <= '0;
            // Transmitter
            tx_state    <= TX_IDLE;
            tx_clk_cnt  <= '0;
            tx_bit_idx  <= '0;
            tx_shift_reg<= '0;
        end else begin
            // ----- Transmit FIFO write -----
            if (tx_wr_i && (tx_cnt != FIFO_DEPTH)) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end

            // ----- Transmitter state machine -----
            case (tx_state)
                TX_IDLE: begin
                    if (!cts_i && (tx_cnt != 0)) begin
                        // Load next byte and start a frame
                        tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 1'b1;
                        tx_cnt       <= tx_cnt - 1'b1;
                        tx_state     <= TX_START;
                        tx_clk_cnt   <= 6'd0;
                    end
                end
                TX_START: begin
                    if (tx_clk_cnt == 6'd63) begin
                        tx_state   <= TX_DATA;
                        tx_clk_cnt <= 6'd0;
                        tx_bit_idx <= 3'd0;
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end
                TX_DATA: begin
                    if (tx_clk_cnt == 6'd63) begin
                        // shift right after the bit period
                        tx_shift_reg <= {1'b0, tx_shift_reg[7:1]};
                        if (tx_bit_idx == 3'd7) begin
                            tx_state <= TX_STOP;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                        end
                        tx_clk_cnt <= 6'd0;
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end
                TX_STOP: begin
                    if (tx_clk_cnt == 6'd63) begin
                        tx_state   <= TX_IDLE;
                        tx_clk_cnt <= 6'd0;
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Transmit output driver
    // ------------------------------------------------------------
    always_comb begin
        case (tx_state)
            TX_IDLE:   txd_o = 1'b1;
            TX_START:  txd_o = 1'b0;
            TX_DATA:   txd_o = tx_shift_reg[0];
            TX_STOP:   txd_o = 1'b1;
            default:   txd_o = 1'b1;
        endcase
    end

    // ------------------------------------------------------------
    // FIFO status outputs (TX)
    // ------------------------------------------------------------
    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    // ------------------------------------------------------------
    // Receiver synchroniser
    // ------------------------------------------------------------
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
    // Receiver state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // Receive FIFO
            rx_wr_ptr   <= '0;
            rx_rd_ptr   <= '0;
            rx_cnt      <= '0;
            // Receiver
            rx_state    <= RX_IDLE;
            rx_clk_cnt  <= '0;
            rx_bit_idx  <= '0;
            rx_shift_reg<= '0;
        end else begin
            // ----- Receiver state machine -----
            case (rx_state)
                RX_IDLE: begin
                    // Detect falling edge (start bit)
                    if (rxd_sync1 && !rxd_sync0) begin
                        // start bit detected
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd31) begin
                        // Move to data bits
                        rx_state   <= RX_DATA;
                        rx_clk_cnt <= 6'd0;
                        rx_bit_idx <= 3'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // Sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state   <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                        end
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // Frame complete, store byte if space
                        if (rx_cnt != FIFO_DEPTH) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 1'b1;
                            rx_cnt    <= rx_cnt + 1'b1;
                        end
                        // Return to idle
                        rx_state   <= RX_IDLE;
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ----- Receive FIFO read (host) -----
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // FIFO status outputs (RX)
    // ------------------------------------------------------------
    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == FIFO_DEPTH);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];

endmodule
