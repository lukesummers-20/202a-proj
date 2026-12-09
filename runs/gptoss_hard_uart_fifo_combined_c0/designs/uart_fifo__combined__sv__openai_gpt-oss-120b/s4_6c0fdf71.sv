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
    //  Transmit FIFO (4‑byte)
    // ------------------------------------------------------------
    localparam TX_FIFO_DEPTH = 2'd4;
    logic [7:0] tx_fifo [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                 // 0‑4

    // write side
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
    //  Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] { TX_IDLE, TX_ACTIVE } tx_state_e;
    tx_state_e  tx_state;
    logic [9:0] tx_shift_reg;
    logic [3:0] tx_bit_cnt;            // 0‑9
    logic [5:0] tx_clk_cnt;            // 0‑63

    // default assignments
    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = (tx_state == TX_ACTIVE) ? tx_shift_reg[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_shift_reg  <= 10'd0;
            tx_bit_cnt   <= 4'd0;
            tx_clk_cnt   <= 6'd0;
            tx_rd_ptr    <= 2'd0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    if (!cts_i && tx_cnt != 3'd0) begin
                        // start a new frame
                        tx_shift_reg <= {1'b1, tx_fifo[tx_rd_ptr], 1'b0}; // {stop, data[7:0], start}
                        tx_state     <= TX_ACTIVE;
                        tx_bit_cnt   <= 4'd0;
                        tx_clk_cnt   <= 6'd0;
                        // remove byte from FIFO
                        tx_rd_ptr <= tx_rd_ptr + 2'd1;
                        tx_cnt    <= tx_cnt - 3'd1;
                    end
                end
                TX_ACTIVE: begin
                    if (tx_clk_cnt == 6'd63) begin
                        tx_clk_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            // frame finished, return to idle
                            tx_state   <= TX_IDLE;
                        end else begin
                            tx_shift_reg <= tx_shift_reg >> 1;
                            tx_bit_cnt  <= tx_bit_cnt + 4'd1;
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
    //  Receive path – synchroniser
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

    // ------------------------------------------------------------
    //  Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    localparam RX_FIFO_DEPTH = 2'd4;
    logic [7:0] rx_fifo [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                // 0‑4

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = (rx_cnt == 3'd0) ? 8'd0 : rx_fifo[rx_rd_ptr];
    assign rts_o      = (rx_cnt == 3'd4);

    // ------------------------------------------------------------
    //  Receive state machine (asynchronous UART)
    // ------------------------------------------------------------
    typedef enum logic [1:0] { RX_IDLE, RX_ACTIVE } rx_state_e;
    rx_state_e  rx_state;
    logic [5:0] rx_clk_cnt;            // 0‑63 within a bit
    logic [3:0] rx_bit_cnt;            // 0‑9
    logic [7:0] rx_shift_reg;

    // detect start edge (falling) on the synchronised line
    logic start_edge;
    assign start_edge = rxd_sync_1 && !rxd_sync_0;

    // write‑enable flag for receive FIFO
    logic rx_fifo_we;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_clk_cnt    <= 6'd0;
            rx_bit_cnt    <= 4'd0;
            rx_shift_reg  <= 8'd0;
            rx_fifo_we    <= 1'b0;
            rx_wr_ptr     <= 2'd0;
            rx_rd_ptr     <= 2'd0;
            rx_cnt        <= 3'd0;
        end else begin
            // default – no write
            rx_fifo_we <= 1'b0;

            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        // start bit seen, begin sampling
                        rx_state    <= RX_ACTIVE;
                        rx_clk_cnt  <= 6'd0;
                        rx_bit_cnt  <= 4'd0;
                    end
                end
                RX_ACTIVE: begin
                    // count clock cycles inside the current bit
                    if (rx_clk_cnt == 6'd63) begin
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end

                    // sample in the middle of the bit (at count 31)
                    if (rx_clk_cnt == 6'd31) begin
                        if (rx_bit_cnt < 4'd8) begin
                            // data bits 0‑7
                            rx_shift_reg[rx_bit_cnt] <= rxd_sync_1;
                        end
                        // advance bit counter
                        rx_bit_cnt <= rx_bit_cnt + 4'd1;

                        // after stop bit (bit 8) we have completed the frame
                        if (rx_bit_cnt == 4'd8) begin
                            // frame complete
                            rx_state <= RX_IDLE;
                            // write to FIFO if not full
                            if (rx_cnt != 3'd4) begin
                                rx_fifo_we <= 1'b1;
                            end
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ---------- FIFO write ----------
            if (rx_fifo_we) begin
                rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                rx_wr_ptr <= rx_wr_ptr + 2'd1;
                rx_cnt    <= rx_cnt + 3'd1;
            end

            // ---------- FIFO read (host) ----------
            if (rx_rd_i && (rx_cnt != 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

endmodule
