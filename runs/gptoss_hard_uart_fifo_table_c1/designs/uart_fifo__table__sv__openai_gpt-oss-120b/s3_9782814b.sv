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
    // Parameters
    // ------------------------------------------------------------
    localparam int BIT_TICKS   = 64;
    localparam int HALF_TICKS  = 32;
    localparam int FIFO_DEPTH  = 4;
    localparam int PTR_W       = 2;            // 2 bits for 0‑3
    localparam int CNT_W       = 3;            // 0‑4

    // ------------------------------------------------------------
    // Types
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_ACTIVE
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_WAIT_HALF,
        RX_BIT
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]            tx_fifo_mem [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0]      tx_wr_ptr;
    logic [PTR_W-1:0]      tx_rd_ptr;
    logic [CNT_W-1:0]      tx_fifo_cnt;

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    tx_state_t              tx_state;
    logic [5:0]             tx_tick_cnt;   // 0‑63
    logic [3:0]             tx_bit_cnt;    // 0‑9
    logic [7:0]             tx_shift_reg;  // data byte being transmitted

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]            rx_fifo_mem [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0]      rx_wr_ptr;
    logic [PTR_W-1:0]      rx_rd_ptr;
    logic [CNT_W-1:0]      rx_fifo_cnt;

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    rx_state_t              rx_state;
    logic [5:0]             rx_tick_cnt;   // 0‑63
    logic [3:0]             rx_bit_cnt;    // 0‑8  (data bits)
    logic [7:0]             rx_shift_reg;  // assemble received byte

    // ------------------------------------------------------------
    // Synchronizer for asynchronous rxd_i
    // ------------------------------------------------------------
    logic rxd_sync0, rxd_sync1, rxd_prev;
    always_ff @(posedge clk) begin
        rxd_sync0 <= rxd_i;
        rxd_sync1 <= rxd_sync0;
        rxd_prev  <= rxd_sync1;
    end

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    // combinational start‑frame request
    logic       start_tx_req;
    logic [7:0] start_tx_byte;
    assign start_tx_req  = (tx_state == TX_IDLE) && (!cts_i) && (tx_fifo_cnt != 0);
    assign start_tx_byte = tx_fifo_mem[tx_rd_ptr];

    // sequential logic
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO pointers / counters
            tx_wr_ptr      <= '0;
            tx_rd_ptr      <= '0;
            tx_fifo_cnt    <= '0;
            // FSM
            tx_state       <= TX_IDLE;
            tx_tick_cnt    <= '0;
            tx_bit_cnt     <= '0;
            tx_shift_reg   <= '0;
        end else begin
            // ---------- write side ----------
            if (tx_wr_i) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr              <= tx_wr_ptr + 1'b1;
                tx_fifo_cnt            <= tx_fifo_cnt + 1'b1;
            end

            // ---------- state machine ----------
            case (tx_state)
                TX_IDLE: begin
                    if (start_tx_req) begin
                        // pop FIFO for transmission
                        tx_rd_ptr      <= tx_rd_ptr + 1'b1;
                        tx_fifo_cnt    <= tx_fifo_cnt - 1'b1;
                        // load shift register
                        tx_shift_reg   <= start_tx_byte;
                        // start frame
                        tx_state       <= TX_ACTIVE;
                        tx_bit_cnt     <= 4'd0;   // start bit
                        tx_tick_cnt    <= 6'd0;
                    end
                end
                TX_ACTIVE: begin
                    if (tx_tick_cnt == BIT_TICKS-1) begin
                        if (tx_bit_cnt == 4'd9) begin
                            // frame finished
                            tx_state    <= TX_IDLE;
                            tx_bit_cnt  <= 4'd0;
                            tx_tick_cnt <= 6'd0;
                        end else begin
                            // next bit
                            tx_bit_cnt  <= tx_bit_cnt + 1'b1;
                            tx_tick_cnt <= 6'd0;
                        end
                    end else begin
                        tx_tick_cnt <= tx_tick_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // transmit output driver
    always_comb begin
        if (tx_state == TX_ACTIVE) begin
            case (tx_bit_cnt)
                4'd0:   txd_o = 1'b0;                         // start
                4'd1:   txd_o = tx_shift_reg[0];
                4'd2:   txd_o = tx_shift_reg[1];
                4'd3:   txd_o = tx_shift_reg[2];
                4'd4:   txd_o = tx_shift_reg[3];
                4'd5:   txd_o = tx_shift_reg[4];
                4'd6:   txd_o = tx_shift_reg[5];
                4'd7:   txd_o = tx_shift_reg[6];
                4'd8:   txd_o = tx_shift_reg[7];
                4'd9:   txd_o = 1'b1;                         // stop
                default: txd_o = 1'b1;
            endcase
        end else begin
            txd_o = 1'b1; // idle
        end
    end

    assign tx_full_o = (tx_fifo_cnt == FIFO_DEPTH);

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    // detect falling edge of idle line
    logic start_edge;
    assign start_edge = rxd_prev && !rxd_sync1;

    // sequential receive FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            // FIFO pointers / counters
            rx_wr_ptr      <= '0;
            rx_rd_ptr      <= '0;
            rx_fifo_cnt    <= '0;
            // FSM
            rx_state       <= RX_IDLE;
            rx_tick_cnt    <= '0;
            rx_bit_cnt     <= '0;
            rx_shift_reg   <= '0;
        end else begin
            // ---------- receive state machine ----------
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        // wait half bit to sample start
                        rx_state    <= RX_WAIT_HALF;
                        rx_tick_cnt <= HALF_TICKS-1;
                    end
                end
                RX_WAIT_HALF: begin
                    if (rx_tick_cnt == 0) begin
                        // start bit sampled (expected 0), move to data bits
                        rx_state    <= RX_BIT;
                        rx_tick_cnt <= BIT_TICKS-1;
                        rx_bit_cnt  <= 4'd0;
                    end else begin
                        rx_tick_cnt <= rx_tick_cnt - 1'b1;
                    end
                end
                RX_BIT: begin
                    if (rx_tick_cnt == 0) begin
                        if (rx_bit_cnt < 8) begin
                            // capture data bit (LSB first)
                            rx_shift_reg[rx_bit_cnt] <= rxd_sync1;
                            rx_bit_cnt  <= rx_bit_cnt + 1'b1;
                            rx_tick_cnt <= BIT_TICKS-1;
                        end else begin
                            // stop bit (ignore value), byte complete
                            // push into FIFO if not full
                            if (rx_fifo_cnt < FIFO_DEPTH) begin
                                rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr               <= rx_wr_ptr + 1'b1;
                                rx_fifo_cnt             <= rx_fifo_cnt + 1'b1;
                            end
                            // return to idle ready for next frame
                            rx_state     <= RX_IDLE;
                            rx_tick_cnt  <= 6'd0;
                            rx_bit_cnt   <= 4'd0;
                        end
                    end else begin
                        rx_tick_cnt <= rx_tick_cnt - 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ---------- receiver read side ----------
            if (rx_rd_i && (rx_fifo_cnt != 0)) begin
                rx_rd_ptr   <= rx_rd_ptr + 1'b1;
                rx_fifo_cnt <= rx_fifo_cnt - 1'b1;
            end
        end
    end

    // output assignments for receiver side
    assign rx_empty_o = (rx_fifo_cnt == 0);
    assign rts_o      = (rx_fifo_cnt == FIFO_DEPTH);
    assign rx_data_o  = (rx_fifo_cnt != 0) ? rx_fifo_mem[rx_rd_ptr] : 8'd0;

endmodule
