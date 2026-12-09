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
    logic [7:0] tx_fifo_mem [0:3];
    logic [1:0] tx_wr_ptr, tx_rd_ptr;
    logic [2:0] tx_cnt;                     // 0‑4

    // write logic
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
        end else if (tx_wr_i && !tx_full_o) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 2'd1;
            tx_cnt    <= tx_cnt + 3'd1;
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_ACTIVE
    } tx_state_t;

    tx_state_t   tx_state, tx_state_next;
    logic [3:0]  tx_bit_cnt;        // 0‑9 (10 bits total)
    logic [5:0]  tx_clk_cnt;        // 0‑63
    logic [7:0]  tx_shift_reg;
    logic [2:0]  cts_start_window;  // counts 4 cycles after cts rise
    logic        cts_prev;

    // cts start‑window handling
    always_ff @(posedge clk) begin
        if (rst) begin
            cts_prev          <= 1'b1;
            cts_start_window  <= 3'd0;
        end else begin
            cts_prev <= cts_i;
            if (!cts_i && cts_prev) begin
                // cts fell (0) – no window needed
                cts_start_window <= 3'd0;
            end else if ( cts_i && !cts_prev) begin
                // cts rose (0→1)
                cts_start_window <= 3'd4; // allow 4 cycles
            end else if (cts_start_window != 3'd0) begin
                cts_start_window <= cts_start_window - 3'd1;
            end
        end
    end

    // Decide if a new frame may be started
    logic start_allowed;
    assign start_allowed = (!cts_i) || (cts_start_window != 3'd0);

    // Transmit FSM combinational next‑state logic
    always_comb begin
        tx_state_next = tx_state;
        case (tx_state)
            TX_IDLE: begin
                if (start_allowed && (tx_cnt != 3'd0)) begin
                    tx_state_next = TX_ACTIVE;
                end
            end
            TX_ACTIVE: begin
                if (tx_bit_cnt == 4'd9 && tx_clk_cnt == 6'd63) begin
                    // frame finished
                    tx_state_next = TX_IDLE;
                end
            end
        endcase
    end

    // Transmit FSM sequential logic
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_bit_cnt    <= 4'd0;
            tx_clk_cnt    <= 6'd0;
            tx_shift_reg  <= 8'd0;
            tx_rd_ptr     <= 2'd0;
            txd_o         <= 1'b1;          // idle high
        end else begin
            tx_state <= tx_state_next;

            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;          // idle
                    if (tx_state_next == TX_ACTIVE) begin
                        // pop FIFO byte
                        tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 2'd1;
                        tx_cnt       <= tx_cnt - 3'd1;
                        // start first bit
                        tx_bit_cnt   <= 4'd0;
                        tx_clk_cnt   <= 6'd0;
                        txd_o        <= 1'b0; // start bit
                    end
                end
                TX_ACTIVE: begin
                    // bit timing
                    if (tx_clk_cnt == 6'd63) begin
                        tx_clk_cnt <= 6'd0;
                        tx_bit_cnt <= tx_bit_cnt + 4'd1;
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 6'd1;
                    end

                    // drive output based on current bit
                    case (tx_bit_cnt)
                        4'd0:   txd_o <= 1'b0;                              // start
                        4'd1:   txd_o <= tx_shift_reg[0];
                        4'd2:   txd_o <= tx_shift_reg[1];
                        4'd3:   txd_o <= tx_shift_reg[2];
                        4'd4:   txd_o <= tx_shift_reg[3];
                        4'd5:   txd_o <= tx_shift_reg[4];
                        4'd6:   txd_o <= tx_shift_reg[5];
                        4'd7:   txd_o <= tx_shift_reg[6];
                        4'd8:   txd_o <= tx_shift_reg[7];
                        default: txd_o <= 1'b1; // stop bit (9)
                    endcase
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO (4‑byte)
    // ------------------------------------------------------------
    logic [7:0] rx_fifo_mem [0:3];
    logic [1:0] rx_wr_ptr, rx_rd_ptr;
    logic [2:0] rx_cnt;                     // 0‑4

    // read logic (host)
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
        end else if (rx_rd_i && !rx_empty_o) begin
            rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_cnt    <= rx_cnt - 3'd1;
        end
    end

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_fifo_mem[rx_rd_ptr];

    // ------------------------------------------------------------
    // Receiver state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_RECEIVE
    } rx_state_t;

    rx_state_t   rx_state, rx_state_next;
    logic [3:0]  rx_bit_cnt;        // 0‑9 (10 bits total)
    logic [5:0]  rx_clk_cnt;        // 0‑63
    logic [7:0]  rx_shift_reg;
    logic        rxd_sync, rxd_sync_d;

    // synchronize rxd_i to clk domain (simple 2‑stage)
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync   <= 1'b1;
            rxd_sync_d <= 1'b1;
        end else begin
            rxd_sync_d <= rxd_sync;
            rxd_sync   <= rxd_i;
        end
    end

    // Detect falling edge (start bit)
    wire start_edge = (rxd_sync_d == 1'b1) && (rxd_sync == 1'b0);

    // Receiver FSM combinational next‑state logic
    always_comb begin
        rx_state_next = rx_state;
        case (rx_state)
            RX_IDLE: begin
                if (start_edge) begin
                    rx_state_next = RX_RECEIVE;
                end
            end
            RX_RECEIVE: begin
                if (rx_bit_cnt == 4'd9 && rx_clk_cnt == 6'd63) begin
                    rx_state_next = RX_IDLE; // frame complete
                end
            end
        endcase
    end

    // Receiver FSM sequential logic
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_bit_cnt    <= 4'd0;
            rx_clk_cnt    <= 6'd0;
            rx_shift_reg  <= 8'd0;
        end else begin
            rx_state <= rx_state_next;

            case (rx_state)
                RX_IDLE: begin
                    if (rx_state_next == RX_RECEIVE) begin
                        // start counting first bit (the start bit itself)
                        rx_bit_cnt <= 4'd0;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_RECEIVE: begin
                    // count bit period
                    if (rx_clk_cnt == 6'd63) begin
                        rx_clk_cnt <= 6'd0;
                        // sample current line (mid‑bit)
                        if (rx_bit_cnt < 4'd8) begin
                            rx_shift_reg[rx_bit_cnt] <= rxd_sync;
                        end
                        // else stop bit – ignored
                        rx_bit_cnt <= rx_bit_cnt + 4'd1;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 6'd1;
                    end

                    // When frame finished, push to FIFO
                    if (rx_bit_cnt == 4'd9 && rx_clk_cnt == 6'd63) begin
                        if (rx_cnt != 3'd4) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 2'd1;
                            rx_cnt    <= rx_cnt + 3'd1;
                        end
                        // else discard (FIFO full)
                    end
                end
            endcase
        end
    end

endmodule
