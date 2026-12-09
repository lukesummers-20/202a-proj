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
    // -------------------------------------------------
    // Types
    // -------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_SEND
    } tx_state_t;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    // -------------------------------------------------
    // Transmit FIFO
    // -------------------------------------------------
    logic [7:0] tx_fifo   [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt; // 0..4

    // -------------------------------------------------
    // Transmit state machine
    // -------------------------------------------------
    tx_state_t  tx_state, tx_state_nxt;
    logic [3:0] tx_bit_cnt;      // 0..9
    logic [5:0] tx_baud_cnt;     // 0..63
    logic [7:0] tx_shift_reg;    // current byte being sent

    // -------------------------------------------------
    // Receive synchronizer and FIFO
    // -------------------------------------------------
    logic [1:0] rxd_sync; // double flop synchronizer

    logic [7:0] rx_fifo   [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt; // 0..4

    // -------------------------------------------------
    // Receive state machine
    // -------------------------------------------------
    rx_state_t  rx_state, rx_state_nxt;
    logic [5:0] rx_baud_cnt;   // counts down
    logic [2:0] rx_bit_idx;   // 0..7
    logic [7:0] rx_shift_reg; // assembled byte
    logic       rx_write_en;   // pulse when a byte is ready to be stored

    // -------------------------------------------------
    // Write enables
    // -------------------------------------------------
    logic tx_write_en;
    logic tx_start_en; // start of a new tx frame (removes byte from FIFO)

    // -------------------------------------------------
    // Read enable for receive FIFO
    // -------------------------------------------------
    logic rx_read_en;

    // -------------------------------------------------
    // Sequential logic
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // Reset all registers
            tx_wr_ptr       <= 2'd0;
            tx_rd_ptr       <= 2'd0;
            tx_cnt          <= 3'd0;
            tx_state        <= TX_IDLE;
            tx_bit_cnt      <= 4'd0;
            tx_baud_cnt     <= 6'd0;
            tx_shift_reg    <= 8'd0;

            rxd_sync        <= 2'b11;
            rx_wr_ptr       <= 2'd0;
            rx_rd_ptr       <= 2'd0;
            rx_cnt          <= 3'd0;
            rx_state        <= RX_IDLE;
            rx_baud_cnt     <= 6'd0;
            rx_bit_idx      <= 3'd0;
            rx_shift_reg    <= 8'd0;
            rx_write_en     <= 1'b0;
        end else begin
            // ---------- Transmit FIFO write ----------
            tx_write_en = tx_wr_i && !tx_full_o;
            if (tx_write_en) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
                tx_cnt    <= tx_cnt + 3'd1;
            end

            // ---------- Transmit state machine ----------
            // Decide if a new frame can start
            tx_start_en = 1'b0;
            if (tx_state == TX_IDLE) begin
                if (!cts_i && (tx_cnt != 3'd0)) begin
                    // Load byte, advance read pointer, decrement count
                    tx_shift_reg <= tx_fifo[tx_rd_ptr];
                    tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                    tx_cnt       <= tx_cnt - 3'd1;
                    tx_state     <= TX_SEND;
                    tx_bit_cnt   <= 4'd0;
                    tx_baud_cnt  <= 6'd0;
                    tx_start_en  <= 1'b1; // indicates removal from FIFO at start bit
                end
            end else begin // TX_SEND
                if (tx_baud_cnt == 6'd63) begin
                    tx_baud_cnt <= 6'd0;
                    if (tx_bit_cnt == 4'd9) begin
                        tx_state   <= TX_IDLE;
                        tx_bit_cnt <= 4'd0;
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 4'd1;
                    end
                end else begin
                    tx_baud_cnt <= tx_baud_cnt + 6'd1;
                end
            end

            // ---------- Receive synchronizer ----------
            rxd_sync[1] <= rxd_sync[0];
            rxd_sync[0] <= rxd_i;

            // ---------- Receive state machine ----------
            rx_write_en = 1'b0;
            case (rx_state)
                RX_IDLE: begin
                    if (rxd_sync[1] && !rxd_sync[0]) begin // falling edge detection
                        rx_state    <= RX_START;
                        rx_baud_cnt <= 6'd32; // wait half bit to sample start
                    end
                end
                RX_START: begin
                    if (rx_baud_cnt == 6'd0) begin
                        // Sample start bit (should be 0), move to data
                        rx_state    <= RX_DATA;
                        rx_bit_idx  <= 3'd0;
                        rx_baud_cnt <= 6'd63;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt - 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_baud_cnt == 6'd0) begin
                        // Sample data bit (LSB first)
                        rx_shift_reg[rx_bit_idx] <= rxd_sync[0];
                        if (rx_bit_idx == 3'd7) begin
                            rx_state    <= RX_STOP;
                            rx_baud_cnt <= 6'd63;
                        end else begin
                            rx_bit_idx  <= rx_bit_idx + 3'd1;
                            rx_baud_cnt <= 6'd63;
                        end
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt - 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_baud_cnt == 6'd0) begin
                        // Stop bit sampled (ignored). Store byte if FIFO not full.
                        if (rx_cnt != 3'd4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                            rx_write_en <= 1'b1;
                        end
                        // Return to idle for next frame
                        rx_state    <= RX_IDLE;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt - 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // ---------- Receive FIFO read ----------
            rx_read_en = rx_rd_i && (rx_cnt != 3'd0);
            if (rx_read_en) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
                rx_cnt    <= rx_cnt - 3'd1;
            end
        end
    end

    // -------------------------------------------------
    // Combinational outputs
    // -------------------------------------------------
    // Transmit output driver
    always_comb begin
        case (tx_state)
            TX_IDLE: txd_o = 1'b1;
            TX_SEND: begin
                case (tx_bit_cnt)
                    4'd0: txd_o = 1'b0;                         // start bit
                    4'd1: txd_o = tx_shift_reg[0];
                    4'd2: txd_o = tx_shift_reg[1];
                    4'd3: txd_o = tx_shift_reg[2];
                    4'd4: txd_o = tx_shift_reg[3];
                    4'd5: txd_o = tx_shift_reg[4];
                    4'd6: txd_o = tx_shift_reg[5];
                    4'd7: txd_o = tx_shift_reg[6];
                    4'd8: txd_o = tx_shift_reg[7];
                    4'd9: txd_o = 1'b1;                         // stop bit
                    default: txd_o = 1'b1;
                endcase
            end
            default: txd_o = 1'b1;
        endcase
    end

    // Transmit FIFO status
    assign tx_full_o = (tx_cnt == 3'd4);

    // Receive FIFO status
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4); // allowed up to 4‑cycle delay

    // Read data output (oldest byte)
    assign rx_data_o = rx_fifo[rx_rd_ptr];

endmodule
