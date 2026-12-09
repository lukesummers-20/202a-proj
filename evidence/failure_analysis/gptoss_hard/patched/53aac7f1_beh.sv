module uart_fifo (
    input  logic       clk,        // system clock
    input  logic       rst,        // active-high synchronous reset
    input  logic       rxd_i,      // serial data in (idle 1)
    output logic       txd_o,      // serial data out (idle 1)
    input  logic       cts_i,     // 1 = do not start a new transmit frame
    output logic       rts_o,      // 1 = receive FIFO is full
    input  logic [7:0] tx_data_i, // byte to transmit
    input  logic       tx_wr_i,    // write tx_data_i into the transmit FIFO
    output logic       tx_full_o,  // transmit FIFO is full
    output logic [7:0] rx_data_o, // oldest received byte
    input  logic       rx_rd_i,    // remove the oldest received byte
    output logic       rx_empty_o  // receive FIFO is empty
);
    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int PTR_W = $clog2(FIFO_DEPTH); // 2

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]                 tx_fifo_mem [FIFO_DEPTH];
    logic [PTR_W-1:0]           tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]                 rx_fifo_mem [FIFO_DEPTH];
    logic [PTR_W-1:0]           rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE  = 2'b00,
        TX_START = 2'b01,
        TX_DATA  = 2'b10,
        TX_STOP  = 2'b11
    } tx_state_t;

    tx_state_t   tx_state;
    logic [5:0]  tx_bit_clk_cnt; // 0..63
    logic [2:0]  tx_bit_idx;     // 0..7
    logic [7:0]  tx_shift_reg;

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE  = 2'b00,
        RX_START = 2'b01,
        RX_DATA  = 2'b10,
        RX_STOP  = 2'b11
    } rx_state_t;

    rx_state_t   rx_state;
    logic [5:0]  rx_bit_clk_cnt; // 0..63
    logic [2:0]  rx_bit_idx;     // 0..7
    logic [7:0]  rx_shift_reg;
    logic [7:0]  rx_capture_reg; // temporary for assembling byte

    // ------------------------------------------------------------
    // Synchronizer for rxd_i
    // ------------------------------------------------------------
    logic rxd_sync_0, rxd_sync_1, rxd_sync_prev;

    // ------------------------------------------------------------
    // Combinational outputs
    // ------------------------------------------------------------
    assign tx_full_o  = (tx_cnt == FIFO_DEPTH);
    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == FIFO_DEPTH);
    assign rx_data_o  = (rx_cnt != 0) ? rx_fifo_mem[rx_rd_ptr] : 8'bx;

    // ------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // --------------------------------------------------------
        // Reset
        // --------------------------------------------------------
        if (rst) begin
            // FIFOs
            tx_wr_ptr   <= '0;
            tx_rd_ptr   <= '0;
            tx_cnt      <= '0;
            rx_wr_ptr   <= '0;
            rx_rd_ptr   <= '0;
            rx_cnt      <= '0;
            // TX
            tx_state        <= TX_IDLE;
            tx_bit_clk_cnt  <= '0;
            tx_bit_idx      <= '0;
            tx_shift_reg    <= '0;
            txd_o           <= 1'b1;
            // RX
            rx_state        <= RX_IDLE;
            rx_bit_clk_cnt  <= '0;
            rx_bit_idx      <= '0;
            rx_shift_reg    <= '0;
            rxd_sync_0      <= 1'b1;
            rxd_sync_1      <= 1'b1;
            rxd_sync_prev   <= 1'b1;
        end else begin
            // ----------------------------------------------------
            // Synchronize rxd_i
            // ----------------------------------------------------
            rxd_sync_0    <= rxd_i;
            rxd_sync_1    <= rxd_sync_0;
            rxd_sync_prev <= rxd_sync_1;

            // ----------------------------------------------------
            // Transmit FIFO write
            // ----------------------------------------------------
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end

            // ----------------------------------------------------
            // Transmit state machine
            // ----------------------------------------------------
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (!cts_i && (tx_cnt != 0)) begin
                        // begin frame
                        tx_shift_reg       <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr          <= tx_rd_ptr + 1'b1;
                        tx_cnt             <= tx_cnt - 1'b1;
                        tx_state           <= TX_START;
                        tx_bit_clk_cnt     <= 6'd0;
                    end
                end
                TX_START: begin
                    txd_o <= 1'b0; // start bit
                    if (tx_bit_clk_cnt == 6'd63) begin
                        tx_bit_clk_cnt <= 6'd0;
                        tx_state       <= TX_DATA;
                        tx_bit_idx     <= 3'd0;
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end
                TX_DATA: begin
                    txd_o <= tx_shift_reg[0]; // LSB first
                    if (tx_bit_clk_cnt == 6'd63) begin
                        // shift right to bring next bit to LSB
                        tx_shift_reg   <= {1'b0, tx_shift_reg[7:1]};
                        tx_bit_clk_cnt <= 6'd0;
                        if (tx_bit_idx == 3'd7) begin
                            tx_state   <= TX_STOP;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                        end
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end
                TX_STOP: begin
                    txd_o <= 1'b1; // stop bit (idle level)
                    if (tx_bit_clk_cnt == 6'd63) begin
                        tx_bit_clk_cnt <= 6'd0;
                        tx_state       <= TX_IDLE;
                    end else begin
                        tx_bit_clk_cnt <= tx_bit_clk_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase

            // ----------------------------------------------------
            // Receive FIFO read (host)
            // ----------------------------------------------------
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end

            // ----------------------------------------------------
            // Receive state machine
            // ----------------------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    // detect falling edge of idle line
                    if (rxd_sync_prev == 1'b1 && rxd_sync_1 == 1'b0) begin
                        rx_state        <= RX_START;
                        rx_bit_clk_cnt  <= 6'd0;
                    end
                end
                RX_START: begin
                    // wait for full bit period (assume 64 clk cycles)
                    if (rx_bit_clk_cnt == 6'd31) begin
                        rx_bit_clk_cnt <= 6'd0;
                        rx_state       <= RX_DATA;
                        rx_bit_idx     <= 3'd0;
                        // optional: could check that start bit was 0
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_bit_clk_cnt == 6'd63) begin
                        // sample data bit (LSB first)
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_1;
                        rx_bit_idx <= rx_bit_idx + 1'b1;
                        rx_bit_clk_cnt <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_bit_clk_cnt == 6'd63) begin
                        // frame finished, push byte if space
                        if (rx_cnt != FIFO_DEPTH) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 1'b1;
                            rx_cnt    <= rx_cnt + 1'b1;
                        end
                        // reset for next frame
                        rx_state        <= RX_IDLE;
                        rx_bit_clk_cnt  <= 6'd0;
                        rx_shift_reg    <= 8'd0;
                    end else begin
                        rx_bit_clk_cnt <= rx_bit_clk_cnt + 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end
endmodule
