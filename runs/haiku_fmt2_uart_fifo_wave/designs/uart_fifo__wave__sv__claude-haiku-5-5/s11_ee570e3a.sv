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

    typedef enum logic [1:0] {
        RX_IDLE  = 2'd0,
        RX_START = 2'd1,
        RX_DATA  = 2'd2,
        RX_STOP  = 2'd3
    } rx_state_t;

    // ---------------- input synchroniser for rxd ----------------
    logic rxq1, rxq2;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxq1 <= 1'b1;
            rxq2 <= 1'b1;
        end else begin
            rxq1 <= rxd_i;
            rxq2 <= rxq1;
        end
    end
    logic rxs;
    assign rxs = rxq2;

    // ---------------- transmit FIFO ----------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;

    // ---------------- transmitter ----------------
    logic       tx_busy;
    logic [9:0] tx_frame;
    logic [3:0] tx_idx;
    logic [5:0] tx_cnt;

    logic tx_start;
    assign tx_start = !tx_busy && (tx_count != 3'd0) && !cts_i;

    assign tx_full_o = (tx_count == 3'd4);
    assign txd_o     = tx_busy ? tx_frame[tx_idx] : 1'b1;

    // ---------------- receive FIFO ----------------
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    // ---------------- receiver ----------------
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [2:0] rx_bidx;
    logic [7:0] rx_sh;

    logic rx_push;
    assign rx_push = (rx_state == RX_STOP) && (rx_cnt == 6'd63) && rxs && (rx_count != 3'd4);

    logic tx_wr_ok, rx_pop;
    assign tx_wr_ok = tx_wr_i && (tx_count != 3'd4);
    assign rx_pop   = rx_rd_i && (rx_count != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp     <= 2'd0;
            tx_rp     <= 2'd0;
            tx_count  <= 3'd0;
            tx_busy   <= 1'b0;
            tx_frame  <= 10'h3FF;
            tx_idx    <= 4'd0;
            tx_cnt    <= 6'd0;
            rx_wp     <= 2'd0;
            rx_rp     <= 2'd0;
            rx_count  <= 3'd0;
            rx_state  <= RX_IDLE;
            rx_cnt    <= 6'd0;
            rx_bidx   <= 3'd0;
            rx_sh     <= 8'd0;
        end else begin
            // ---- transmit FIFO write / pop ----
            if (tx_wr_ok) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start) begin
                tx_rp    <= tx_rp + 2'd1;
                tx_busy  <= 1'b1;
                tx_frame <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_idx   <= 4'd0;
                tx_cnt   <= 6'd0;
            end else if (tx_busy) begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_idx == 4'd9) begin
                        tx_busy <= 1'b0;
                        tx_idx  <= 4'd0;
                    end else begin
                        tx_idx <= tx_idx + 4'd1;
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
            if (tx_wr_ok && !tx_start)
                tx_count <= tx_count + 3'd1;
            else if (!tx_wr_ok && tx_start)
                tx_count <= tx_count - 3'd1;

            // ---- receive FIFO write / pop ----
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            if (rx_push && !rx_pop)
                rx_count <= rx_count + 3'd1;
            else if (!rx_push && rx_pop)
                rx_count <= rx_count - 3'd1;

            // ---- receiver state machine ----
            case (rx_state)
                RX_IDLE: begin
                    if (!rxs) begin
                        rx_cnt   <= 6'd0;
                        rx_state <= RX_START;
                    end
                end
                RX_START: begin
                    if (rx_cnt == 6'd31) begin
                        rx_cnt <= 6'd0;
                        if (!rxs) begin
                            rx_state <= RX_DATA;
                            rx_bidx  <= 3'd0;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt <= 6'd0;
                        rx_sh  <= {rxs, rx_sh[7:1]};
                        if (rx_bidx == 3'd7)
                            rx_state <= RX_STOP;
                        else
                            rx_bidx <= rx_bidx + 3'd1;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt   <= 6'd0;
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
