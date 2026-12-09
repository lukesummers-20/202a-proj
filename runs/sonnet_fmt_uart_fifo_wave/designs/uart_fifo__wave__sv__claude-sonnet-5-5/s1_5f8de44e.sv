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

    // ---------------- TX ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;
    logic       tx_busy;
    logic [5:0] tx_baud;
    logic [3:0] tx_bitn;
    logic [7:0] tx_shift;

    logic tx_push, tx_start;

    always_comb begin
        tx_push  = tx_wr_i && (tx_count != 3'd4);
        tx_start = !tx_busy && !cts_i && (tx_count != 3'd0);
    end

    assign tx_full_o = (tx_count == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_count <= 3'd0;
            tx_busy  <= 1'b0;
            tx_baud  <= 6'd0;
            tx_bitn  <= 4'd0;
            tx_shift <= 8'hFF;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_push && !tx_start)
                tx_count <= tx_count + 3'd1;
            else if (!tx_push && tx_start)
                tx_count <= tx_count - 3'd1;

            if (tx_start) begin
                tx_shift <= tx_mem[tx_rp];
                tx_rp    <= tx_rp + 2'd1;
                txd_o    <= 1'b0;
                tx_busy  <= 1'b1;
                tx_baud  <= 6'd0;
                tx_bitn  <= 4'd0;
            end else if (tx_busy) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    if (tx_bitn == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        txd_o    <= tx_shift[0];
                        tx_shift <= {1'b1, tx_shift[7:1]};
                        tx_bitn  <= tx_bitn + 4'd1;
                    end
                end
            end
        end
    end

    // ---------------- RX ----------------
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_RUN = 1'b1} rx_state_t;
    rx_state_t  rx_state;

    logic       rx_m, rx_s;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bitn;
    logic [7:0] rx_shift;
    logic       pend;
    logic [5:0] pend_cnt;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;

    logic rx_store, rx_pop;

    always_comb begin
        rx_store = pend && (pend_cnt == 6'd0) && (rx_count != 3'd4);
        rx_pop   = rx_rd_i && (rx_count != 3'd0);
    end

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_count == 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_m     <= 1'b1;
            rx_s     <= 1'b1;
            rx_state <= RX_IDLE;
            rx_cnt   <= 6'd0;
            rx_bitn  <= 4'd0;
            rx_shift <= 8'd0;
            pend     <= 1'b0;
            pend_cnt <= 6'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
            rts_o    <= 1'b0;
        end else begin
            rx_m <= rxd_i;
            rx_s <= rx_m;

            // receive FSM
            case (rx_state)
                RX_IDLE: begin
                    if (!rx_s) begin
                        rx_state <= RX_RUN;
                        rx_cnt   <= 6'd0;
                        rx_bitn  <= 4'd0;
                    end
                end
                RX_RUN: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_bitn == 4'd0) begin
                        if (rx_cnt == 6'd31) begin
                            if (rx_s) begin
                                rx_state <= RX_IDLE;
                            end else begin
                                rx_cnt  <= 6'd0;
                                rx_bitn <= 4'd1;
                            end
                        end
                    end else if (rx_cnt == 6'd63) begin
                        if (rx_bitn == 4'd9) begin
                            rx_state <= RX_IDLE;
                            if (rx_s) begin
                                pend     <= 1'b1;
                                pend_cnt <= 6'd48;
                            end
                        end else begin
                            rx_shift <= {rx_s, rx_shift[7:1]};
                            rx_bitn  <= rx_bitn + 4'd1;
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            // pending store countdown
            if (pend) begin
                if (pend_cnt == 6'd0) begin
                    pend <= 1'b0;
                end else begin
                    pend_cnt <= pend_cnt - 6'd1;
                end
            end

            // FIFO
            if (rx_store) begin
                rx_mem[rx_wp] <= rx_shift;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            if (rx_store && !rx_pop)
                rx_count <= rx_count + 3'd1;
            else if (!rx_store && rx_pop)
                rx_count <= rx_count - 3'd1;

            rts_o <= (rx_count == 3'd4);
        end
    end

endmodule
