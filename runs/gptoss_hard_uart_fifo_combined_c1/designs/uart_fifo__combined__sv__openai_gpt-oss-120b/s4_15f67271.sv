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
    // Types
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_BUSY
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_SAMPLE
    } rx_state_t;

    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam FIFO_DEPTH = 4;
    localparam PTR_W      = 2; // log2(4)

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0] tx_fifo [FIFO_DEPTH];
    logic [PTR_W-1:0] tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0] rx_fifo [FIFO_DEPTH];
    logic [PTR_W-1:0] rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    tx_state_t   tx_state;
    logic [3:0]  tx_bit_idx;          // 0..9
    logic [5:0]  tx_bit_timer;       // counts 0..63
    logic [7:0]  tx_curr_byte;

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    rx_state_t   rx_state;
    logic [3:0]  rx_bit_cnt;         // 0..9
    logic [5:0]  rx_bit_timer;       // counts 0..63 (or 32 for first half)
    logic [7:0]  rx_shift_reg;
    logic        rxd_i_d;            // delayed version for edge detection

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // synchronous reset
        if (rst) begin
            // TX FIFO
            tx_wr_ptr      <= '0;
            tx_rd_ptr      <= '0;
            tx_cnt         <= '0;

            // TX state
            tx_state       <= TX_IDLE;
            tx_bit_idx     <= '0;
            tx_bit_timer   <= '0;
            tx_curr_byte   <= '0;

            // RX FIFO
            rx_wr_ptr      <= '0;
            rx_rd_ptr      <= '0;
            rx_cnt         <= '0;

            // RX state
            rx_state       <= RX_IDLE;
            rx_bit_cnt     <= '0;
            rx_bit_timer   <= '0;
            rx_shift_reg   <= '0;

            // line sampling
            rxd_i_d        <= 1'b1;
        end else begin
            // ----------------------------------------------------
            // Transmit FIFO write
            // ----------------------------------------------------
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end

            // ----------------------------------------------------
            // Transmit state machine
            // ----------------------------------------------------
            case (tx_state)
                TX_IDLE: begin
                    if (!cts_i && tx_cnt != 0) begin
                        // start a new frame
                        tx_state       <= TX_BUSY;
                        tx_bit_idx     <= 4'd0;
                        tx_bit_timer   <= 6'd63; // first bit will be held 64 cycles total
                        // load byte and remove from FIFO
                        tx_curr_byte   <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr      <= tx_rd_ptr + 1'b1;
                        tx_cnt         <= tx_cnt - 1'b1;
                    end
                end
                TX_BUSY: begin
                    if (tx_bit_timer == 0) begin
                        if (tx_bit_idx == 4'd9) begin
                            // stop bit finished
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_bit_idx   <= tx_bit_idx + 1'b1;
                            tx_bit_timer <= 6'd63;
                        end
                    end else begin
                        tx_bit_timer <= tx_bit_timer - 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase

            // ----------------------------------------------------
            // Receive line sampling (edge detection)
            // ----------------------------------------------------
            rxd_i_d <= rxd_i; // register current input

            // ----------------------------------------------------
            // Receive state machine
            // ----------------------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_i == 1'b0 && rxd_i_d == 1'b1) begin
                        // detected falling edge – start sampling
                        rx_state     <= RX_SAMPLE;
                        rx_bit_cnt   <= 4'd0;
                        rx_bit_timer <= 6'd31; // half‑bit wait before first sample
                        rx_shift_reg <= 8'd0;
                    end
                end
                RX_SAMPLE: begin
                    if (rx_bit_timer == 0) begin
                        // sample current bit
                        if (rx_bit_cnt == 0) begin
                            // start bit – ignore (should be 0)
                        end else if (rx_bit_cnt >= 1 && rx_bit_cnt <= 8) begin
                            rx_shift_reg[rx_bit_cnt-1] <= rxd_i;
                        end else if (rx_bit_cnt == 9) begin
                            // stop bit – push byte if FIFO not full
                            if (rx_cnt < FIFO_DEPTH) begin
                                rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr <= rx_wr_ptr + 1'b1;
                                rx_cnt    <= rx_cnt + 1'b1;
                            end
                        end

                        // advance to next bit or finish
                        if (rx_bit_cnt == 9) begin
                            rx_state   <= RX_IDLE;
                        end else begin
                            rx_bit_cnt   <= rx_bit_cnt + 1'b1;
                            rx_bit_timer <= 6'd63; // full‑bit wait for next sample
                        end
                    end else begin
                        rx_bit_timer <= rx_bit_timer - 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ----------------------------------------------------
            // Receive FIFO read (host)
            // ----------------------------------------------------
            if (rx_rd_i && rx_cnt != 0) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Combinational output logic
    // ------------------------------------------------------------
    // TX output bit generation
    always_comb begin
        if (tx_state == TX_BUSY) begin
            case (tx_bit_idx)
                4'd0:               txd_o = 1'b0;                     // start
                4'd1:               txd_o = tx_curr_byte[0];
                4'd2:               txd_o = tx_curr_byte[1];
                4'd3:               txd_o = tx_curr_byte[2];
                4'd4:               txd_o = tx_curr_byte[3];
                4'd5:               txd_o = tx_curr_byte[4];
                4'd6:               txd_o = tx_curr_byte[5];
                4'd7:               txd_o = tx_curr_byte[6];
                4'd8:               txd_o = tx_curr_byte[7];
                4'd9:               txd_o = 1'b1;                     // stop
                default:            txd_o = 1'b1;
            endcase
        end else begin
            txd_o = 1'b1; // idle
        end
    end

    // TX FIFO full flag
    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    // RX FIFO signals
    assign rx_empty_o = (rx_cnt == 0);
    assign rx_data_o  = (rx_cnt != 0) ? rx_fifo[rx_rd_ptr] : 8'd0; // unspecified when empty
    assign rts_o      = (rx_cnt == FIFO_DEPTH); // may be delayed up to a few cycles; direct assign is acceptable

endmodule
