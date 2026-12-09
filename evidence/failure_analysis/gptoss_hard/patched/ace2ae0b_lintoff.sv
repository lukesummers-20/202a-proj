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
    // Transmit FIFO (4‑deep)
    // ------------------------------------------------------------
    localparam TX_FIFO_DEPTH = 4;
    typedef logic [$clog2(TX_FIFO_DEPTH)-1:0] tx_ptr_t;

    logic [7:0]               tx_fifo_mem [TX_FIFO_DEPTH];
    tx_ptr_t                  tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(TX_FIFO_DEPTH+1)-1:0] tx_cnt; // 0‑4

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= '0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end
        end
    end

    // read side (pop when a frame starts)
    logic pop_tx_fifo;
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_rd_ptr <= '0;
        end else if (pop_tx_fifo) begin
            tx_rd_ptr <= tx_rd_ptr + 1'b1;
            tx_cnt    <= tx_cnt - 1'b1;
        end
    end

    assign tx_full_o = (tx_cnt == TX_FIFO_DEPTH);
    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t   tx_state, tx_state_next;
    logic [5:0]  tx_bit_timer;        // counts 0‑63
    logic [2:0]  tx_bit_idx;          // 0‑7 for data bits
    logic [7:0]  tx_shift_reg;
    logic        tx_busy;             // = (tx_state != TX_IDLE)

    // bit timer (64 clk per bit)
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_bit_timer <= 6'd0;
        end else if (tx_state != TX_IDLE) begin
            if (tx_bit_timer == 6'd0)
                tx_bit_timer <= 6'd63; // reload for next bit
            else
                tx_bit_timer <= tx_bit_timer - 1'b1;
        end else begin
            tx_bit_timer <= 6'd0;
        end
    end

    // state transition
    always_comb begin
        tx_state_next = tx_state;
        pop_tx_fifo   = 1'b0;
        case (tx_state)
            TX_IDLE: begin
                if (!cts_i && tx_cnt != 0) begin
                    tx_state_next = TX_START;
                end
            end
            TX_START: begin
                if (tx_bit_timer == 6'd0) begin
                    tx_state_next = TX_DATA;
                end
            end
            TX_DATA: begin
                if (tx_bit_timer == 6'd0) begin
                    if (tx_bit_idx == 3'd7) begin
                        tx_state_next = TX_STOP;
                    end
                end
            end
            TX_STOP: begin
                if (tx_bit_timer == 6'd0) begin
                    tx_state_next = TX_IDLE;
                end
            end
        endcase
    end

    // state register
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state    <= TX_IDLE;
            tx_bit_idx  <= 3'd0;
            tx_shift_reg<= 8'd0;
        end else begin
            tx_state <= tx_state_next;
            // start of a new frame: load shift register and pop FIFO
            if (tx_state == TX_IDLE && tx_state_next == TX_START) begin
                tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                pop_tx_fifo  <= 1'b1;
                tx_bit_idx   <= 3'd0;
            end
            // advance data bit index
            if (tx_state == TX_DATA && tx_state_next == TX_DATA && tx_bit_timer == 6'd0) begin
                tx_bit_idx <= tx_bit_idx + 1'b1;
            end
        end
    end

    assign tx_busy = (tx_state != TX_IDLE);

    // output driver
    always_comb begin
        txd_o = 1'b1; // idle high
        case (tx_state)
            TX_START: txd_o = 1'b0;
            TX_DATA:  txd_o = tx_shift_reg[tx_bit_idx];
            TX_STOP:  txd_o = 1'b1;
            default:  txd_o = 1'b1;
        endcase
    end

    // ------------------------------------------------------------
    // Receive FIFO (4‑deep)
    // ------------------------------------------------------------
    localparam RX_FIFO_DEPTH = 4;
    typedef logic [$clog2(RX_FIFO_DEPTH)-1:0] rx_ptr_t;

    logic [7:0]               rx_fifo_mem [RX_FIFO_DEPTH];
    rx_ptr_t                  rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(RX_FIFO_DEPTH+1)-1:0] rx_cnt; // 0‑4

    // write side (push when a frame finishes)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= '0;
            rx_cnt    <= '0;
        end else if (/*push condition*/ 1'b0) begin
            // placeholder, will be driven by receiver FSM
        end
    end

    // read side (pop on rx_rd_i)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
        end else if (rx_rd_i && !rx_empty_o) begin
            rx_rd_ptr <= rx_rd_ptr + 1'b1;
            rx_cnt    <= rx_cnt - 1'b1;
        end
    end

    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == RX_FIFO_DEPTH);

    // output the oldest byte
    assign rx_data_o = rx_fifo_mem[rx_rd_ptr];

    // ------------------------------------------------------------
    // Receive state machine (assumes 64‑clk bit period)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    rx_state_t   rx_state, rx_state_next;
    logic [5:0]  rx_bit_timer;   // 0‑63
    logic [2:0]  rx_bit_idx;     // 0‑7
    logic [7:0]  rx_shift_reg;
    logic        rxd_sync, rxd_sync_d; // for edge detection

    // synchronise rxd_i
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync   <= 1'b1;
            rxd_sync_d <= 1'b1;
        end else begin
            rxd_sync_d <= rxd_sync;
            rxd_sync   <= rxd_i;
        end
    end

    // next‑state logic
    always_comb begin
        rx_state_next = rx_state;
        case (rx_state)
            RX_IDLE: begin
                if (rxd_sync_d == 1'b1 && rxd_sync == 1'b0) // falling edge = start bit
                    rx_state_next = RX_START;
            end
            RX_START: begin
                if (rx_bit_timer == 6'd0)
                    rx_state_next = RX_DATA;
            end
            RX_DATA: begin
                if (rx_bit_timer == 6'd0 && rx_bit_idx == 3'd7)
                    rx_state_next = RX_STOP;
            end
            RX_STOP: begin
                if (rx_bit_timer == 6'd0)
                    rx_state_next = RX_IDLE;
            end
        endcase
    end

    // state register and timers
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state     <= RX_IDLE;
            rx_bit_timer <= 6'd0;
            rx_bit_idx   <= 3'd0;
            rx_shift_reg <= 8'd0;
        end else begin
            rx_state <= rx_state_next;
            // timer handling
            case (rx_state)
                RX_IDLE: begin
                    rx_bit_timer <= 6'd0;
                end
                RX_START: begin
                    if (rx_bit_timer == 6'd0) begin
                        // wait half bit to sample middle of start (already low)
                        rx_bit_timer <= 6'd31; // 32 cycles total (half of 64)
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_bit_timer == 6'd0) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync;
                        if (rx_bit_idx == 3'd7) begin
                            rx_bit_timer <= 6'd63; // stop bit period
                        end else begin
                            rx_bit_idx   <= rx_bit_idx + 1'b1;
                            rx_bit_timer <= 6'd63;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_bit_timer == 6'd0) begin
                        // store byte into FIFO if not full
                        if (rx_cnt != RX_FIFO_DEPTH) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 1'b1;
                            rx_cnt    <= rx_cnt + 1'b1;
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 1'b1;
                    end
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // End of module
    // ------------------------------------------------------------
endmodule
