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
    logic [7:0] tx_fifo [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;   // write / read pointers
    logic [2:0] tx_cnt;                // 0‑4 bytes in FIFO

    // Transmit state machine
    typedef enum logic [1:0] {TX_IDLE, TX_SEND} tx_state_t;
    tx_state_t   tx_state;
    logic [3:0] tx_bit_cnt;            // 0‑9 (bit index)
    logic [5:0] tx_baud_cnt;           // 0‑63 (baud tick counter)
    logic [7:0] tx_shift_reg;          // byte currently being sent

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;   // write / read pointers
    logic [2:0] rx_cnt;                // 0‑4 bytes in FIFO

    // Receive state machine
    typedef enum logic [1:0] {RX_IDLE, RX_RECEIVE} rx_state_t;
    rx_state_t   rx_state;
    logic [3:0] rx_bit_cnt;            // 0‑9 (bit index)
    logic [5:0] rx_baud_cnt;           // 0‑63 (baud tick counter)
    logic [7:0] rx_shift_reg;          // assembling received byte

    // ------------------------------------------------------------
    // Outputs derived from FIFO status
    // ------------------------------------------------------------
    assign tx_full_o  = (tx_cnt == 3'd4);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    // data output (unspecified when empty)
    assign rx_data_o  = rx_fifo[rx_rd_ptr];

    // ------------------------------------------------------------
    // Transmit logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_baud_cnt   <= 6'd0;
            tx_bit_cnt    <= 4'd0;
            txd_o         <= 1'b1;
            tx_cnt        <= 3'd0;
            tx_wr_ptr     <= 2'd0;
            tx_rd_ptr     <= 2'd0;
        end else begin
            // ----- write request -----
            if (tx_wr_i) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr           <= tx_wr_ptr + 2'd1;
                tx_cnt              <= tx_cnt + 3'd1;
            end

            // ----- state machine -----
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (!cts_i && (tx_cnt != 3'd0)) begin
                        // start new frame
                        tx_shift_reg <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1; // byte leaves FIFO now
                        tx_state     <= TX_SEND;
                        tx_bit_cnt   <= 4'd0;   // start bit
                        tx_baud_cnt  <= 6'd0;
                        txd_o        <= 1'b0;   // start bit (0)
                    end
                end
                TX_SEND: begin
                    if (tx_baud_cnt == 6'd63) begin
                        // finished current bit
                        tx_baud_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            // stop bit finished
                            tx_state  <= TX_IDLE;
                            txd_o     <= 1'b1;
                        end else begin
                            // move to next bit
                            tx_bit_cnt <= tx_bit_cnt + 4'd1;
                            // drive next bit
                            unique case (tx_bit_cnt + 4'd1)
                                4'd0: txd_o <= 1'b0;                      // start (never reaches here)
                                4'd1: txd_o <= tx_shift_reg[0];
                                4'd2: txd_o <= tx_shift_reg[1];
                                4'd3: txd_o <= tx_shift_reg[2];
                                4'd4: txd_o <= tx_shift_reg[3];
                                4'd5: txd_o <= tx_shift_reg[4];
                                4'd6: txd_o <= tx_shift_reg[5];
                                4'd7: txd_o <= tx_shift_reg[6];
                                4'd8: txd_o <= tx_shift_reg[7];
                                4'd9: txd_o <= 1'b1;                      // stop
                                default: txd_o <= 1'b1;
                            endcase
                        end
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 6'd1;
                        // hold current txd_o
                    end
                end
                default: begin
                    tx_state <= TX_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_baud_cnt <= 6'd0;
            rx_bit_cnt  <= 4'd0;
            rx_cnt      <= 3'd0;
            rx_wr_ptr   <= 2'd0;
            rx_rd_ptr   <= 2'd0;
            rx_shift_reg<= 8'd0;
        end else begin
            // ----- read request -----
            if (rx_rd_i && (rx_cnt != 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end

            // ----- state machine -----
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        // detected start bit (line went low)
                        rx_state    <= RX_RECEIVE;
                        rx_bit_cnt  <= 4'd0;   // start bit index
                        rx_baud_cnt <= 6'd0;
                        rx_shift_reg<= 8'd0;
                    end
                end
                RX_RECEIVE: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // finished a bit period
                        rx_baud_cnt <= 6'd0;
                        if (rx_bit_cnt == 4'd9) begin
                            // stop bit just finished – frame complete
                            if (rx_cnt < 3'd4) begin
                                rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr           <= rx_wr_ptr + 2'd1;
                                rx_cnt              <= rx_cnt + 3'd1;
                            end
                            // otherwise discard the byte
                            rx_state   <= RX_IDLE;
                        end else begin
                            // advance to next bit
                            rx_bit_cnt <= rx_bit_cnt + 4'd1;
                            // sample data bits (ignore start bit)
                            if (rx_bit_cnt >= 4'd1 && rx_bit_cnt <= 4'd8) begin
                                rx_shift_reg[rx_bit_cnt-1] <= rxd_i;
                            end
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 6'd1;
                    end
                end
                default: begin
                    rx_state <= RX_IDLE;
                end
            endcase
        end
    end
endmodule
