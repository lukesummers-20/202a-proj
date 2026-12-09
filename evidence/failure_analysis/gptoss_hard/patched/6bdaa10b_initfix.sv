/* verilator lint_off BLKANDNBLK */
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
    typedef logic [7:0] fifo_t;
    fifo_t                tx_fifo_mem [0:3];
    logic [1:0]          tx_wptr, tx_rptr;
    logic [2:0]          tx_cnt;               // 0‑4

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE = 2'b00,
        TX_SEND = 2'b01
    } tx_state_e;
    tx_state_e            tx_state;
    logic [9:0]          tx_shift;             // {stop, data[7:0], start}
    logic [5:0]          tx_clk_cnt;           // 0‑63
    logic [3:0]          tx_bit_cnt;           // 0‑9

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    fifo_t                rx_fifo_mem [0:3];
    logic [1:0]          rx_wptr, rx_rptr;
    logic [2:0]          rx_cnt;               // 0‑4

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE  = 2'b00,
        RX_START = 2'b01,
        RX_DATA  = 2'b10,
        RX_STOP  = 2'b11
    } rx_state_e;
    rx_state_e            rx_state;
    logic [5:0]          rx_clk_cnt;           // 0‑63
    logic [2:0]          rx_bit_cnt;           // 0‑7
    logic [7:0]          rx_shift;             // received data bits

    // ------------------------------------------------------------
    // Synchronizer for async rxd_i
    // ------------------------------------------------------------
    logic [1:0]          rxd_sync;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
        end else begin
            rxd_sync[0] <= rxd_i;
            rxd_sync[1] <= rxd_sync[0];
        end
    end
    logic rxd_falling; assign rxd_falling = (rxd_sync[1] && !rxd_sync[0]);

    // ------------------------------------------------------------
    // Transmit FIFO write logic
    // ------------------------------------------------------------
    logic tx_write_en; assign tx_write_en = tx_wr_i && (tx_cnt < 4);
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr <= 2'd0;
        end else if (tx_write_en) begin
            tx_fifo_mem[tx_wptr] <= tx_data_i;
            tx_wptr <= tx_wptr + 2'd1;
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine & FIFO read (pop) logic
    // ------------------------------------------------------------
    logic tx_start_frame;
    logic [7:0] tx_pop_byte;
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_cnt        <= 3'd0;
            tx_rptr       <= 2'd0;
            tx_shift      <= 10'b1111111111;
            tx_clk_cnt    <= 6'd0;
            tx_bit_cnt    <= 4'd0;
        end else begin
            // Determine if a new frame may be started
            tx_start_frame = (tx_state == TX_IDLE) && !cts_i && (tx_cnt > 0);

            // Pop byte if starting a frame
            if (tx_start_frame) begin
                tx_pop_byte = tx_fifo_mem[tx_rptr];
                tx_rptr     <= tx_rptr + 2'd1;
            end

            // Update FIFO count (write then pop)
            tx_cnt <= tx_cnt + (tx_write_en ? 3'd1 : 3'd0)
                           - (tx_start_frame ? 3'd1 : 3'd0);

            // Transmit state machine
            case (tx_state)
                TX_IDLE: begin
                    if (tx_start_frame) begin
                        // load shift register: {stop, data[7:0], start}
                        tx_shift   <= {1'b1, tx_pop_byte, 1'b0};
                        tx_bit_cnt <= 4'd0;
                        tx_clk_cnt <= 6'd0;
                        tx_state   <= TX_SEND;
                    end
                end
                TX_SEND: begin
                    if (tx_clk_cnt == 6'd63) begin
                        tx_clk_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            // frame complete
                            tx_state <= TX_IDLE;
                        end else begin
                            // shift to next bit
                            tx_shift   <= {1'b0, tx_shift[9:1]};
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
    // Transmit output assignments
    // ------------------------------------------------------------
    assign txd_o     = (tx_state == TX_SEND) ? tx_shift[0] : 1'b1;
    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Receive FIFO read logic (host side)
    // ------------------------------------------------------------
    logic rx_read_en; assign rx_read_en = rx_rd_i && (rx_cnt > 0);
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rptr <= 2'd0;
        end else if (rx_read_en) begin
            rx_rptr <= rx_rptr + 2'd1;
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO write logic (from receiver)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wptr <= 2'd0;
            rx_cnt  <= 3'd0;
        end else if (rx_state == RX_STOP && rx_clk_cnt == 6'd63) begin
            // end of stop bit, push received byte if space
            if (rx_cnt < 4) begin
                rx_fifo_mem[rx_wptr] <= rx_shift;
                rx_wptr <= rx_wptr + 2'd1;
                rx_cnt  <= rx_cnt + 3'd1;
            end
        end else if (rx_read_en) begin
            // decrement count after host read
            rx_cnt <= rx_cnt - 3'd1;
        end
    end

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state   <= RX_IDLE;
            rx_clk_cnt <= 6'd0;
            rx_bit_cnt <= 3'd0;
            rx_shift   <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_falling) begin
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // start bit period finished, move to data bits
                        rx_state   <= RX_DATA;
                        rx_clk_cnt <= 6'd0;
                        rx_bit_cnt <= 3'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // sample data bit (LSB first)
                        rx_shift[rx_bit_cnt] <= rxd_sync[0];
                        if (rx_bit_cnt == 3'd7) begin
                            // all data bits received, go to stop
                            rx_state   <= RX_STOP;
                        end else begin
                            rx_bit_cnt <= rx_bit_cnt + 3'd1;
                        end
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // stop bit period finished, return to idle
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
    // Receive output assignments
    // ------------------------------------------------------------
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_fifo_mem[rx_rptr];
    // rts_o may be delayed up to 4 cycles; we use a 1‑cycle pipeline
    logic rts_reg;
    always_ff @(posedge clk) begin
        if (rst) rts_reg <= 1'b0;
        else    rts_reg <= (rx_cnt == 3'd4);
    end
    assign rts_o = rts_reg;

endmodule
