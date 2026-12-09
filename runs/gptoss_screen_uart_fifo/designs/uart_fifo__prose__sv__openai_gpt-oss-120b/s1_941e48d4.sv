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
    localparam TX_FIFO_DEPTH = 4;
    typedef logic [$clog2(TX_FIFO_DEPTH)-1:0] fifo_ptr_t;

    logic [7:0]               tx_fifo_mem [TX_FIFO_DEPTH];
    fifo_ptr_t                tx_fifo_head;
    fifo_ptr_t                tx_fifo_tail;
    logic [$clog2(TX_FIFO_DEPTH+1)-1:0] tx_fifo_cnt; // 0..4

    // write side
    logic tx_fifo_write_en;
    assign tx_fifo_write_en = tx_wr_i && !tx_full_o;

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t    tx_state, tx_state_nxt;
    logic [5:0]   tx_bit_timer;      // counts 0‑63
    logic [2:0]   tx_bit_cnt;        // 0‑7 data bits
    logic [7:0]   tx_shift_reg;
    logic         tx_start_pulse;    // one‑cycle pulse when start bit begins

    // ------------------------------------------------------------
    // Receive synchronizer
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
    wire rxd_sync = rxd_sync_1;

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    localparam RX_FIFO_DEPTH = 4;
    typedef logic [$clog2(RX_FIFO_DEPTH)-1:0] rxfifo_ptr_t;

    logic [7:0]                rx_fifo_mem [RX_FIFO_DEPTH];
    rxfifo_ptr_t               rx_fifo_head;
    rxfifo_ptr_t               rx_fifo_tail;
    logic [$clog2(RX_FIFO_DEPTH+1)-1:0] rx_fifo_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_RECEIVING
    } rx_state_t;

    rx_state_t      rx_state, rx_state_nxt;
    logic [5:0]     rx_bit_timer;     // 0‑63
    logic signed [3:0] rx_bit_cnt;    // -1 = start, 0‑7 data, 8 = stop
    logic [7:0]     rx_shift_reg;

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // TX FIFO reset
            tx_fifo_head <= '0;
            tx_fifo_tail <= '0;
            tx_fifo_cnt  <= '0;

            // TX FSM reset
            tx_state     <= TX_IDLE;
            tx_bit_timer <= '0;
            tx_bit_cnt   <= '0;
            tx_shift_reg <= '0;
            tx_start_pulse <= 1'b0;

            // RX FIFO reset
            rx_fifo_head <= '0;
            rx_fifo_tail <= '0;
            rx_fifo_cnt  <= '0;

            // RX FSM reset
            rx_state     <= RX_IDLE;
            rx_bit_timer <= '0;
            rx_bit_cnt   <= -1;
            rx_shift_reg <= '0;
        end else begin
            // ---------- TX FIFO write ----------
            if (tx_fifo_write_en) begin
                tx_fifo_mem[tx_fifo_tail] <= tx_data_i;
                tx_fifo_tail <= tx_fifo_tail + 1'b1;
                tx_fifo_cnt  <= tx_fifo_cnt + 1'b1;
            end

            // ---------- TX FSM ----------
            // default: hold values
            tx_state_nxt   = tx_state;
            tx_bit_timer   = (tx_state != TX_IDLE) ? tx_bit_timer + 1'b1 : 6'd0;
            tx_start_pulse = 1'b0;

            case (tx_state)
                TX_IDLE: begin
                    if ((tx_fifo_cnt != 0) && !cts_i) begin
                        // start new frame
                        tx_shift_reg   = tx_fifo_mem[tx_fifo_head];
                        tx_fifo_head   = tx_fifo_head + 1'b1;
                        tx_fifo_cnt    = tx_fifo_cnt - 1'b1;
                        tx_state_nxt   = TX_START;
                        tx_bit_timer   = 6'd0;
                        tx_start_pulse = 1'b1;
                    end
                end
                TX_START: begin
                    if (tx_bit_timer == 6'd63) begin
                        tx_state_nxt = TX_DATA;
                        tx_bit_timer = 6'd0;
                        tx_bit_cnt   = 3'd0;
                    end
                end
                TX_DATA: begin
                    if (tx_bit_timer == 6'd63) begin
                        // shift to next bit
                        tx_shift_reg = {1'b0, tx_shift_reg[7:1]}; // LSB first
                        if (tx_bit_cnt == 3'd7) begin
                            tx_state_nxt = TX_STOP;
                        end else begin
                            tx_bit_cnt   = tx_bit_cnt + 1'b1;
                        end
                        tx_bit_timer = 6'd0;
                    end
                end
                TX_STOP: begin
                    if (tx_bit_timer == 6'd63) begin
                        // frame finished
                        tx_state_nxt = TX_IDLE;
                        tx_bit_timer = 6'd0;
                    end
                end
            endcase

            tx_state <= tx_state_nxt;

            // ---------- RX FSM ----------
            rx_state_nxt = rx_state;
            rx_bit_timer = (rx_state == RX_RECEIVING) ? rx_bit_timer + 1'b1 : 6'd0;

            case (rx_state)
                RX_IDLE: begin
                    if (rxd_sync == 1'b0) begin // falling edge -> start bit
                        rx_state_nxt = RX_RECEIVING;
                        rx_bit_timer = 6'd0;
                        rx_bit_cnt   = -4'sd1; // -1 indicates start bit
                    end
                end
                RX_RECEIVING: begin
                    // sample in the middle of each bit period
                    if (rx_bit_timer == 6'd31) begin
                        if (rx_bit_cnt == -4'sd1) begin
                            // start bit (should be 0); just advance
                            rx_bit_cnt = 4'sd0;
                        end else if (rx_bit_cnt >= 4'sd0 && rx_bit_cnt <= 4'sd7) begin
                            // data bits LSB first
                            rx_shift_reg[rx_bit_cnt] = rxd_sync;
                            rx_bit_cnt = rx_bit_cnt + 1'b1;
                        end else if (rx_bit_cnt == 4'sd8) begin
                            // stop bit sampled; accept byte
                            if (rx_fifo_cnt < RX_FIFO_DEPTH) begin
                                rx_fifo_mem[rx_fifo_tail] = rx_shift_reg;
                                rx_fifo_tail = rx_fifo_tail + 1'b1;
                                rx_fifo_cnt  = rx_fifo_cnt + 1'b1;
                            end
                            // return to idle waiting for next start
                            rx_state_nxt = RX_IDLE;
                        end
                    end
                end
            endcase

            rx_state   <= rx_state_nxt;
        end
    end

    // ------------------------------------------------------------
    // TX output driver
    // ------------------------------------------------------------
    always_comb begin
        case (tx_state)
            TX_IDLE : txd_o = 1'b1;
            TX_START: txd_o = 1'b0;
            TX_DATA : txd_o = tx_shift_reg[0];
            TX_STOP : txd_o = 1'b1;
            default : txd_o = 1'b1;
        endcase
    end

    // ------------------------------------------------------------
    // TX FIFO status
    // ------------------------------------------------------------
    assign tx_full_o = (tx_fifo_cnt == TX_FIFO_DEPTH);

    // ------------------------------------------------------------
    // RX FIFO read side
    // ------------------------------------------------------------
    // Host read
    always_ff @(posedge clk) begin
        if (rst) begin
            // already cleared above
        end else if (rx_rd_i && (rx_fifo_cnt != 0)) begin
            rx_fifo_head <= rx_fifo_head + 1'b1;
            rx_fifo_cnt  <= rx_fifo_cnt - 1'b1;
        end
    end

    assign rx_empty_o = (rx_fifo_cnt == 0);
    assign rts_o       = (rx_fifo_cnt == RX_FIFO_DEPTH);

    // Output oldest byte when not empty
    assign rx_data_o = (rx_fifo_cnt != 0) ? rx_fifo_mem[rx_fifo_head] : 8'b0;

endmodule
