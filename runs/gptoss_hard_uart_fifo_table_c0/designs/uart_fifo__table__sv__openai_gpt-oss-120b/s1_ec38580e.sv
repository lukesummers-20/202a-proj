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
    // Typedefs
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        TX_IDLE,
        TX_SEND
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // ------------------------------------------------------------
    // Transmit FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                     // 0..4
    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Receive FIFO (depth 4)
    // ------------------------------------------------------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                    // 0..4
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rd_ptr];

    // ------------------------------------------------------------
    // Synchronizer for rxd_i
    // ------------------------------------------------------------
    logic sync_rxd0, sync_rxd1;
    logic rxd_falling;

    // ------------------------------------------------------------
    // Transmit side registers
    // ------------------------------------------------------------
    tx_state_t      tx_state;
    logic [7:0]     tx_shift_reg;
    logic [3:0]     tx_bit_cnt;      // 0=start, 1..8=data, 9=stop
    logic [5:0]     tx_cycle_cnt;    // 0..63

    // ------------------------------------------------------------
    // Receive side registers
    // ------------------------------------------------------------
    rx_state_t      rx_state;
    logic [7:0]     rx_shift_reg;
    logic [3:0]     rx_bit_phase;    // 0=start,1..8=data,9=stop
    logic [5:0]     rx_cycle_cnt;    // 0..63

    // ------------------------------------------------------------
    // Main sequential block
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // Synchronizer
            sync_rxd0       <= 1'b1;
            sync_rxd1       <= 1'b1;
            rxd_falling     <= 1'b0;

            // Transmit FIFO
            tx_wr_ptr       <= 2'd0;
            tx_rd_ptr       <= 2'd0;
            tx_cnt          <= 3'd0;

            // Receive FIFO
            rx_wr_ptr       <= 2'd0;
            rx_rd_ptr       <= 2'd0;
            rx_cnt          <= 3'd0;

            // Transmit logic
            tx_state        <= TX_IDLE;
            tx_shift_reg    <= 8'd0;
            tx_bit_cnt      <= 4'd0;
            tx_cycle_cnt    <= 6'd0;
            txd_o           <= 1'b1;

            // Receive logic
            rx_state        <= RX_IDLE;
            rx_shift_reg    <= 8'd0;
            rx_bit_phase    <= 4'd0;
            rx_cycle_cnt    <= 6'd0;
        end else begin
            // ----------------------------------------------------
            // Input synchronizer
            // ----------------------------------------------------
            sync_rxd0   <= rxd_i;
            sync_rxd1   <= sync_rxd0;
            rxd_falling <= (sync_rxd0 == 1'b1) && (sync_rxd1 == 1'b0);

            // ----------------------------------------------------
            // Transmit FIFO write
            // ----------------------------------------------------
            if (tx_wr_i && (tx_cnt < 3'd4)) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end

            // ----------------------------------------------------
            // Transmit state machine
            // ----------------------------------------------------
            case (tx_state)
                TX_IDLE: begin
                    if (cts_i == 1'b0 && tx_cnt != 3'd0) begin
                        // Load next byte and start frame
                        tx_shift_reg <= tx_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;
                        tx_state     <= TX_SEND;
                        tx_bit_cnt   <= 4'd0;          // start bit index
                        tx_cycle_cnt <= 6'd0;
                        txd_o        <= 1'b0;          // start bit
                    end else begin
                        txd_o <= 1'b1;                  // idle
                    end
                end
                TX_SEND: begin
                    if (tx_cycle_cnt == 6'd63) begin
                        tx_cycle_cnt <= 6'd0;
                        if (tx_bit_cnt == 4'd9) begin
                            // Frame complete
                            tx_state <= TX_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            // Advance to next bit
                            // tx_bit_cnt holds the *current* bit being transmitted
                            // Use its old value to decide next output
                            if (tx_bit_cnt == 4'd0) begin
                                txd_o <= tx_shift_reg[0]; // data bit 0
                            end else if (tx_bit_cnt >= 4'd1 && tx_bit_cnt <= 4'd7) begin
                                txd_o <= tx_shift_reg[tx_bit_cnt];
                            end else if (tx_bit_cnt == 4'd8) begin
                                txd_o <= 1'b1; // stop bit
                            end else begin
                                txd_o <= 1'b1;
                            end
                            tx_bit_cnt <= tx_bit_cnt + 4'd1;
                        end
                    end else begin
                        tx_cycle_cnt <= tx_cycle_cnt + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase

            // ----------------------------------------------------
            // Receive state machine
            // ----------------------------------------------------
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_falling) begin
                        rx_state      <= RX_START;
                        rx_cycle_cnt <= 6'd0;
                        rx_bit_phase  <= 4'd0; // start bit
                    end
                end
                RX_START, RX_DATA, RX_STOP: begin
                    if (rx_cycle_cnt == 6'd63) begin
                        rx_cycle_cnt <= 6'd0;
                        // End of current bit period
                        if (rx_bit_phase == 4'd0) begin
                            // Finished start bit
                            rx_bit_phase <= 4'd1;
                            rx_state     <= RX_DATA;
                        end else if (rx_bit_phase >= 4'd1 && rx_bit_phase <= 4'd8) begin
                            // Capture data bit (LSB first)
                            rx_shift_reg[rx_bit_phase-1] <= sync_rxd1;
                            if (rx_bit_phase == 4'd8) begin
                                rx_bit_phase <= 4'd9; // stop bit next
                                rx_state     <= RX_STOP;
                            end else begin
                                rx_bit_phase <= rx_bit_phase + 4'd1;
                                // stay in RX_DATA
                            end
                        end else if (rx_bit_phase == 4'd9) begin
                            // Stop bit complete, store byte if space
                            if (rx_cnt < 3'd4) begin
                                rx_mem[rx_wr_ptr] <= rx_shift_reg;
                                rx_wr_ptr          <= rx_wr_ptr + 2'd1;
                                rx_cnt             <= rx_cnt + 3'd1;
                            end
                            // Return to idle, ready for next frame
                            rx_state     <= RX_IDLE;
                        end
                    end else begin
                        rx_cycle_cnt <= rx_cycle_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ----------------------------------------------------
            // Receive FIFO read
            // ----------------------------------------------------
            if (rx_rd_i && (rx_cnt != 3'd0)) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end
endmodule
