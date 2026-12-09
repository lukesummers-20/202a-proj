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
localparam TX_FIFO_DEPTH = 4;
logic [7:0]            tx_fifo_mem [0:TX_FIFO_DEPTH-1];
logic [$clog2(TX_FIFO_DEPTH)-1:0] tx_wr_ptr, tx_rd_ptr;
logic [2:0]            tx_cnt;               // 0..4

// write side
always_ff @(posedge clk) begin
    if (rst) begin
        tx_wr_ptr <= '0;
        tx_cnt    <= 3'd0;
    end else begin
        if (tx_wr_i && !tx_full_o) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 1'b1;
            tx_cnt    <= tx_cnt + 1'b1;
        end
    end
end

assign tx_full_o = (tx_cnt == TX_FIFO_DEPTH);

// ------------------------------------------------------------
// Transmit state machine
// ------------------------------------------------------------
typedef enum logic [1:0] {
    TX_IDLE,
    TX_BUSY
} tx_state_t;

tx_state_t   tx_state;
logic [3:0]   tx_bit_cnt;          // 0..9   (10 bits total)
logic [5:0]   tx_bit_timer;        // 0..63
logic [9:0]   tx_shift_reg;        // {stop, data[7:0], start}

// pop FIFO at start of frame
always_ff @(posedge clk) begin
    if (rst) begin
        tx_state      <= TX_IDLE;
        txd_o         <= 1'b1;
        tx_bit_cnt    <= 4'd0;
        tx_bit_timer  <= 6'd0;
        tx_shift_reg  <= 10'd0;
    end else begin
        case (tx_state)
            TX_IDLE: begin
                txd_o <= 1'b1;
                if (!cts_i && tx_cnt != 0) begin
                    // start a new frame
                    tx_state <= TX_BUSY;
                    // dequeue oldest byte
                    tx_shift_reg <= {1'b1, tx_fifo_mem[tx_rd_ptr], 1'b0}; // stop, data, start
                    tx_rd_ptr    <= tx_rd_ptr + 1'b1;
                    tx_cnt       <= tx_cnt - 1'b1;
                    tx_bit_cnt   <= 4'd0;
                    tx_bit_timer <= 6'd63; // first data bit will be sampled after start bit
                end
            end
            TX_BUSY: begin
                // output current LSB of shift register
                txd_o <= tx_shift_reg[0];
                if (tx_bit_timer == 0) begin
                    // move to next bit
                    tx_shift_reg <= {1'b1, tx_shift_reg[9:1]}; // shift right, fill with stop=1
                    tx_bit_cnt   <= tx_bit_cnt + 1'b1;
                    tx_bit_timer <= 6'd63; // next bit period
                    if (tx_bit_cnt == 4'd9) begin
                        // last bit (stop) transmitted
                        tx_state <= TX_IDLE;
                    end
                end else begin
                    tx_bit_timer <= tx_bit_timer - 1'b1;
                end
            end
            default: tx_state <= TX_IDLE;
        endcase
    end
end

// ------------------------------------------------------------
// Receive synchronizer and edge detection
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
// Receive FIFO (depth 4)
// ------------------------------------------------------------
localparam RX_FIFO_DEPTH = 4;
logic [7:0]            rx_fifo_mem [0:RX_FIFO_DEPTH-1];
logic [$clog2(RX_FIFO_DEPTH)-1:0] rx_wr_ptr, rx_rd_ptr;
logic [2:0]            rx_cnt;               // 0..4

always_ff @(posedge clk) begin
    if (rst) begin
        rx_rd_ptr <= '0;
        rx_cnt    <= 3'd0;
    end else begin
        if (rx_rd_i && (rx_cnt != 0)) begin
            rx_rd_ptr <= rx_rd_ptr + 1'b1;
            rx_cnt    <= rx_cnt - 1'b1;
        end
    end
end

assign rx_empty_o = (rx_cnt == 0);
assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];
assign rts_o      = (rx_cnt == RX_FIFO_DEPTH);

// ------------------------------------------------------------
// Receive state machine
// ------------------------------------------------------------
typedef enum logic [1:0] {
    RX_IDLE,
    RX_START,
    RX_DATA,
    RX_STOP
} rx_state_t;

rx_state_t   rx_state;
logic [5:0]  rx_bit_timer;   // counts down 0..63
logic [3:0]  rx_bit_cnt;     // 0..7 data bits
logic [7:0]  rx_shift_reg;

// default assignments
always_ff @(posedge clk) begin
    if (rst) begin
        rx_state      <= RX_IDLE;
        rx_bit_timer  <= 6'd0;
        rx_bit_cnt    <= 4'd0;
        rx_shift_reg  <= 8'd0;
    end else begin
        case (rx_state)
            RX_IDLE: begin
                if (rxd_sync_1 == 1'b1 && rxd_sync_0 == 1'b0) begin
                    // detected falling edge -> possible start bit
                    rx_state     <= RX_START;
                    rx_bit_timer <= 6'd31; // wait half bit period
                end
            end
            RX_START: begin
                if (rx_bit_timer == 0) begin
                    // sample start bit
                    if (rxd_sync_1 == 1'b0) begin
                        // valid start
                        rx_state      <= RX_DATA;
                        rx_bit_cnt    <= 4'd0;
                        rx_bit_timer  <= 6'd63; // wait full bit period for first data bit
                    end else begin
                        // false start, go back idle
                        rx_state <= RX_IDLE;
                    end
                end else begin
                    rx_bit_timer <= rx_bit_timer - 1'b1;
                end
            end
            RX_DATA: begin
                if (rx_bit_timer == 0) begin
                    // sample data bit
                    rx_shift_reg[rx_bit_cnt] <= rxd_sync_1;
                    if (rx_bit_cnt == 4'd7) begin
                        rx_state     <= RX_STOP;
                        rx_bit_timer <= 6'd63;
                    end else begin
                        rx_bit_cnt   <= rx_bit_cnt + 1'b1;
                        rx_bit_timer <= 6'd63;
                    end
                end else begin
                    rx_bit_timer <= rx_bit_timer - 1'b1;
                end
            end
            RX_STOP: begin
                if (rx_bit_timer == 0) begin
                    // sample stop bit (normally should be 1)
                    // push received byte into FIFO if space
                    if (rx_cnt != RX_FIFO_DEPTH) begin
                        rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                        rx_wr_ptr <= rx_wr_ptr + 1'b1;
                        rx_cnt    <= rx_cnt + 1'b1;
                    end
                    // return to idle, ready for next frame
                    rx_state <= RX_IDLE;
                end else begin
                    rx_bit_timer <= rx_bit_timer - 1'b1;
                end
            end
            default: rx_state <= RX_IDLE;
        endcase
    end
end

endmodule
