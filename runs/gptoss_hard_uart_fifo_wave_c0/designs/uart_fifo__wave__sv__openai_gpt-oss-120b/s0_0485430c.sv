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
    // Transmit FIFO (4‑byte deep)
    // ------------------------------------------------------------
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;   // write/read pointers
    logic       tx_fifo_full, tx_fifo_empty;

    assign tx_fifo_empty = (tx_wr_ptr == tx_rd_ptr);
    assign tx_fifo_full  = ((tx_wr_ptr + 2'b1) == tx_rd_ptr);
    assign tx_full_o     = tx_fifo_full;

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
        end else if (tx_wr_i && !tx_fifo_full) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 2'd1;
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine (fixed 64 clk per bit)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t    tx_state;
    logic [3:0]   tx_bit_cnt;      // 0=start,1‑8=data,9=stop
    logic [5:0]   tx_baud_cnt;     // 0‑63
    logic [7:0]   tx_shift_reg;    // data byte being transmitted

    // combinational output driver
    logic txd_comb;
    always_comb begin
        if (tx_state == TX_BUSY) begin
            if (tx_bit_cnt == 4'd0)       txd_comb = 1'b0;                 // start bit
            else if (tx_bit_cnt >= 4'd1 && tx_bit_cnt <= 4'd8)
                txd_comb = tx_shift_reg[tx_bit_cnt-1];               // data bits LSB first
            else                          txd_comb = 1'b1;                 // stop bit
        end else begin
            txd_comb = 1'b1; // idle line
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            txd_o         <= 1'b1;
            tx_bit_cnt    <= 4'd0;
            tx_baud_cnt   <= 6'd0;
            tx_shift_reg  <= 8'd0;
            tx_rd_ptr     <= 2'd0;
        end else begin
            txd_o <= txd_comb; // drive output each cycle

            case (tx_state)
                TX_IDLE: begin
                    if (!tx_fifo_empty && !cts_i) begin
                        // start a new frame
                        tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1; // byte leaves FIFO at start
                        tx_state     <= TX_BUSY;
                        tx_bit_cnt   <= 4'd0;            // start bit
                        tx_baud_cnt  <= 6'd0;
                    end
                end
                TX_BUSY: begin
                    if (tx_baud_cnt == 6'd63) begin
                        tx_baud_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin   // stop bit finished
                            tx_state   <= TX_IDLE;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 4'd1; // advance to next bit
                        end
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte deep)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;   // write/read pointers
    logic       rx_fifo_full, rx_fifo_empty;

    assign rx_fifo_empty = (rx_wr_ptr == rx_rd_ptr);
    assign rx_fifo_full  = ((rx_wr_ptr + 2'b1) == rx_rd_ptr);
    assign rx_empty_o    = rx_fifo_empty;
    assign rts_o         = rx_fifo_full;

    // read side (host)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
        end else if (rx_rd_i && !rx_fifo_empty) begin
            rx_rd_ptr <= rx_rd_ptr + 2'd1;
        end
    end

    // output data (stable while FIFO not empty)
    always_comb begin
        if (!rx_fifo_empty)
            rx_data_o = rx_fifo_mem[rx_rd_ptr];
        else
            rx_data_o = 8'd0; // unspecified when empty
    end

    // ------------------------------------------------------------
    // Receiver state machine (asynchronous start, 64 clk per bit)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t    rx_state;
    logic [5:0]  rx_baud_cnt;    // 0‑63
    logic [3:0]  rx_bit_idx;     // 0‑7 data bits
    logic [7:0]  rx_shift_reg;
    logic        rxd_sync_0, rxd_sync_1, rxd_sync_2; // synchronizers

    // Simple 3‑stage synchronizer for rxd_i to avoid metastability
    always_ff @(posedge clk) begin
        if (rst) begin
            {rxd_sync_2, rxd_sync_1, rxd_sync_0} <= 3'b111;
        end else begin
            rxd_sync_2 <= rxd_sync_1;
            rxd_sync_1 <= rxd_sync_0;
            rxd_sync_0 <= rxd_i;
        end
    end

    // edge detection on synchronized signal
    wire rxd_falling = (rxd_sync_1 == 1'b1) && (rxd_sync_2 == 1'b0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_baud_cnt   <= 6'd0;
            rx_bit_idx    <= 4'd0;
            rx_shift_reg  <= 8'd0;
            rx_wr_ptr     <= 2'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_falling) begin
                        // detected start bit edge
                        rx_state    <= RX_START;
                        rx_baud_cnt <= 6'd0; // start counting first full bit period
                        rx_bit_idx  <= 4'd0;
                    end
                end
                RX_START: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // first data bit ready to sample
                        rx_baud_cnt <= 6'd0;
                        rx_state    <= RX_DATA;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_2;
                        rx_baud_cnt <= 6'd0;
                        if (rx_bit_idx == 4'd7) begin
                            // last data bit captured, move to stop bit
                            rx_state   <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 4'd1;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // stop bit period elapsed – store byte (if space)
                        if (!rx_fifo_full) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                        end
                        // return to idle, ready for next frame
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
endmodule
