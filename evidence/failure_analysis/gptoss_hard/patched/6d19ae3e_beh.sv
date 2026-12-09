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
    localparam int BIT_PERIOD = 64;
    localparam int BIT_CNT_MAX = 9;          // 0..9 (10 bits per frame)

    // ------------------------------------------------------------
    // Types
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE = 2'b00,
        TX_BUSY = 2'b01
    } tx_state_t;

    typedef enum logic [2:0] {
        RX_IDLE        = 3'd0,
        RX_WAIT_HALF   = 3'd1,
        RX_RECEIVING   = 3'd2,
        RX_DONE        = 3'd3
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (4‑deep)
    // ------------------------------------------------------------
    logic [7:0]                tx_fifo   [0:3];
    logic [1:0]                tx_wr_ptr;
    logic [1:0]                tx_rd_ptr;
    logic [2:0]                tx_cnt;          // 0..4

    // ------------------------------------------------------------
    // Receive FIFO (4‑deep)
    // ------------------------------------------------------------
    logic [7:0]                rx_fifo   [0:3];
    logic [1:0]                rx_wr_ptr;
    logic [1:0]                rx_rd_ptr;
    logic [2:0]                rx_cnt;          // 0..4

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    tx_state_t                 tx_state;
    logic [9:0]                tx_shift_reg;    // start(0), data[7:0], stop(1)
    logic [5:0]                tx_bit_cnt;      // 0..9
    logic [5:0]                tx_clk_cnt;      // 0..63

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    rx_state_t                 rx_state;
    logic [5:0]                rx_clk_cnt;      // down‑counter for sampling
    logic [3:0]                rx_bit_cnt;      // 0..8 (8 data bits + stop)
    logic [7:0]                rx_shift_reg;    // received data bits (LSB first)

    // ------------------------------------------------------------
    // Synchronizer for rxd_i
    // ------------------------------------------------------------
    logic [1:0]                rxd_sync;

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign tx_full_o  = (tx_cnt == 3'd4);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_fifo[rx_rd_ptr]; // valid when !rx_empty_o

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // ----------------------------------------------------------------
        // Reset
        // ----------------------------------------------------------------
        if (rst) begin
            // FIFOs
            tx_wr_ptr   <= 2'd0;
            tx_rd_ptr   <= 2'd0;
            tx_cnt      <= 3'd0;
            rx_wr_ptr   <= 2'd0;
            rx_rd_ptr   <= 2'd0;
            rx_cnt      <= 3'd0;

            // TX side
            tx_state    <= TX_IDLE;
            tx_shift_reg<= 10'b1111111111;
            tx_bit_cnt  <= 6'd0;
            tx_clk_cnt  <= 6'd0;
            txd_o       <= 1'b1;

            // RX side
            rxd_sync    <= 2'b11;
            rx_state    <= RX_IDLE;
            rx_clk_cnt  <= 6'd0;
            rx_bit_cnt  <= 4'd0;
            rx_shift_reg<= 8'd0;
        end else begin
            // ----------------------------------------------------------------
            // FIFO write (TX)
            // ----------------------------------------------------------------
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr           <= tx_wr_ptr + 1'b1;
                tx_cnt              <= tx_cnt + 1'b1;
            end

            // ----------------------------------------------------------------
            // Synchronizer for rxd_i
            // ----------------------------------------------------------------
            rxd_sync <= {rxd_sync[0], rxd_i};

            // ----------------------------------------------------------------
            // Transmit state machine
            // ----------------------------------------------------------------
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (!cts_i && (tx_cnt != 0)) begin
                        // Load next byte from FIFO
                        tx_shift_reg <= {1'b1, tx_fifo[tx_rd_ptr], 1'b0}; // stop, data, start
                        tx_rd_ptr    <= tx_rd_ptr + 1'b1;
                        tx_cnt       <= tx_cnt - 1'b1;

                        tx_bit_cnt   <= 6'd0;               // will count 0..9
                        tx_clk_cnt   <= BIT_PERIOD - 1;    // 63
                        tx_state     <= TX_BUSY;
                        txd_o        <= 1'b0;               // start bit immediately
                    end
                end
                TX_BUSY: begin
                    if (tx_clk_cnt == 0) begin
                        // Move to next bit
                        tx_shift_reg <= {1'b0, tx_shift_reg[9:1]}; // shift right
                        tx_bit_cnt   <= tx_bit_cnt + 1'b1;
                        tx_clk_cnt   <= BIT_PERIOD - 1;
                        txd_o        <= tx_shift_reg[1]; // new LSB after shift
                        if (tx_bit_cnt == BIT_CNT_MAX) begin
                            // Finished stop bit
                            tx_state <= TX_IDLE;
                            txd_o    <= 1'b1;
                        end
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt - 1'b1;
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase

            // ----------------------------------------------------------------
            // Receive state machine
            // ----------------------------------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    // Detect falling edge (idle high -> start bit)
                    if (rxd_sync[1] && !rxd_sync[0]) begin
                        rx_state   <= RX_WAIT_HALF;
                        rx_clk_cnt <= (BIT_PERIOD >> 1) - 1; // 31 (half period)
                    end
                end
                RX_WAIT_HALF: begin
                    if (rx_clk_cnt == 0) begin
                        // Sample start bit (should be 0) and start data bits
                        rx_bit_cnt <= 4'd0; // first data bit
                        rx_clk_cnt <= BIT_PERIOD - 1;
                        rx_state   <= RX_RECEIVING;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt - 1'b1;
                    end
                end
                RX_RECEIVING: begin
                    if (rx_clk_cnt == 0) begin
                        // Sample current bit
                        if (rx_bit_cnt < 8) begin
                            rx_shift_reg[rx_bit_cnt] <= rxd_sync[0];
                        end
                        // Advance bit counter
                        rx_bit_cnt <= rx_bit_cnt + 1'b1;
                        if (rx_bit_cnt == 8) begin
                            // Completed stop bit; store byte if FIFO not full
                            if (rx_cnt < 4) begin
                                rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr          <= rx_wr_ptr + 1'b1;
                                rx_cnt             <= rx_cnt + 1'b1;
                            end
                            rx_state <= RX_IDLE;
                        end else begin
                            // Prepare for next bit
                            rx_clk_cnt <= BIT_PERIOD - 1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt - 1'b1;
                    end
                end
                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase

            // ----------------------------------------------------------------
            // FIFO read (RX)
            // ----------------------------------------------------------------
            if (rx_rd_i && !rx_empty_o) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end
endmodule
