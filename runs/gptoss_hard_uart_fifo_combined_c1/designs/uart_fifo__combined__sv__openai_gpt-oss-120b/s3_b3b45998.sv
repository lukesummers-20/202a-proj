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
    localparam FIFO_DEPTH = 4;
    localparam PTR_W      = 2;               // log2(FIFO_DEPTH)

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]               tx_fifo_mem [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0]          tx_wr_ptr;
    logic [PTR_W-1:0]          tx_rd_ptr;
    logic [2:0]               tx_cnt;        // 0..4

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]               rx_fifo_mem [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0]          rx_wr_ptr;
    logic [PTR_W-1:0]          rx_rd_ptr;
    logic [2:0]               rx_cnt;        // 0..4

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [0:0] { TX_IDLE, TX_BUSY } tx_state_t;
    tx_state_t                tx_state;
    logic [5:0]               tx_bit_cnt;   // 0..63
    logic [3:0]               tx_bit_idx;   // 0..9
    logic [7:0]               tx_shift;

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] { RX_IDLE, RX_START, RX_DATA, RX_STOP } rx_state_t;
    rx_state_t                rx_state;
    logic [5:0]               rx_timer;       // counts clock cycles inside a bit
    logic [2:0]               rx_bit_idx;     // 0..7 data bits
    logic [7:0]               rx_shift;
    logic                     rxd_sync0, rxd_sync1;

    // ------------------------------------------------------------
    // Synchronizer for rxd_i (to avoid metastability)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync0 <= 1'b1;
            rxd_sync1 <= 1'b1;
        end else begin
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO write logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_wr_i && (tx_cnt < 4)) begin
                tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Transmit state machine (including FIFO pop)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state    <= TX_IDLE;
            txd_o       <= 1'b1;
            tx_bit_cnt  <= 6'd0;
            tx_bit_idx  <= 4'd0;
            tx_shift    <= 8'd0;
            tx_rd_ptr   <= '0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (!cts_i && (tx_cnt > 0)) begin
                        // Pop FIFO and start frame
                        tx_shift   <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr  <= tx_rd_ptr + 1'b1;
                        tx_cnt    <= tx_cnt - 1'b1;
                        tx_state   <= TX_BUSY;
                        tx_bit_idx <= 4'd0;
                        tx_bit_cnt <= 6'd0;
                    end
                end
                TX_BUSY: begin
                    // Output current bit
                    case (tx_bit_idx)
                        4'd0:   txd_o <= 1'b0;                 // start
                        4'd1:   txd_o <= tx_shift[0];
                        4'd2:   txd_o <= tx_shift[1];
                        4'd3:   txd_o <= tx_shift[2];
                        4'd4:   txd_o <= tx_shift[3];
                        4'd5:   txd_o <= tx_shift[4];
                        4'd6:   txd_o <= tx_shift[5];
                        4'd7:   txd_o <= tx_shift[6];
                        4'd8:   txd_o <= tx_shift[7];
                        4'd9:   txd_o <= 1'b1;                 // stop
                        default: txd_o <= 1'b1;
                    endcase

                    if (tx_bit_cnt == 6'd63) begin
                        tx_bit_cnt <= 6'd0;
                        if (tx_bit_idx == 4'd9) begin
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                        end
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 1'b1;
                    end
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Transmit FIFO full flag
    // ------------------------------------------------------------
    assign tx_full_o = (tx_cnt == 4);

    // ------------------------------------------------------------
    // Receive state machine (including FIFO push)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_timer    <= 6'd0;
            rx_bit_idx  <= 3'd0;
            rx_shift    <= 8'd0;
            rx_wr_ptr   <= '0;
            rx_cnt      <= 3'd0;
            rx_rd_ptr   <= '0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_sync1 == 1'b1 && rxd_sync0 == 1'b0) begin
                        // detected falling edge -> start bit
                        rx_state <= RX_START;
                        rx_timer <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_timer == 6'd31) begin
                        // middle of start bit, move to data
                        rx_state   <= RX_DATA;
                        rx_timer   <= 6'd0;
                        rx_bit_idx <= 3'd0;
                    end else begin
                        rx_timer <= rx_timer + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_timer == 6'd63) begin
                        // sample data bit
                        rx_shift[rx_bit_idx] <= rxd_sync0;
                        rx_bit_idx <= rx_bit_idx + 1'b1;
                        rx_timer   <= 6'd0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end
                    end else begin
                        rx_timer <= rx_timer + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_timer == 6'd63) begin
                        // stop bit sampled (ignored)
                        if (rx_cnt < 4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift;
                            rx_wr_ptr <= rx_wr_ptr + 1'b1;
                            rx_cnt    <= rx_cnt + 1'b1;
                        end
                        // else discard
                        rx_state <= RX_IDLE;
                        rx_timer <= 6'd0;
                    end else begin
                        rx_timer <= rx_timer + 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO read (host request)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            // rx_cnt already cleared in reset block above
        end else begin
            if (rx_rd_i && (rx_cnt > 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign rx_empty_o = (rx_cnt == 0);
    assign rx_data_o  = (rx_cnt == 0) ? 8'bx : rx_fifo_mem[rx_rd_ptr];
    assign rts_o      = (rx_cnt == 4) ? 1'b1 : 1'b0;

endmodule
