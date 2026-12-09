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

    // ------------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;

    logic       tx_busy;
    logic [9:0] tx_frame;   // {stop, data[7:0], start}
    logic [3:0] tx_idx;     // bit index 0..9
    logic [5:0] tx_cnt;     // clk cycles within bit 0..63

    logic       tx_push;
    logic       tx_pop;

    assign tx_push = tx_wr_i;
    assign tx_pop  = !tx_busy && !cts_i && (tx_count != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
            tx_busy   <= 1'b0;
            tx_frame  <= 10'h3FF;
            tx_idx    <= 4'd0;
            tx_cnt    <= 6'd0;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr         <= tx_wr_ptr + 2'd1;
            end

            if (tx_pop) begin
                tx_frame  <= {1'b1, tx_mem[tx_rd_ptr], 1'b0};
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
                tx_busy   <= 1'b1;
                tx_idx    <= 4'd0;
                tx_cnt    <= 6'd0;
            end else if (tx_busy) begin
                tx_cnt <= tx_cnt + 6'd1;   // wraps 63 -> 0
                if (tx_cnt == 6'd63) begin
                    if (tx_idx == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_idx <= tx_idx + 4'd1;
                    end
                end
            end

            tx_count <= tx_count + {2'b00, tx_push} - {2'b00, tx_pop};
        end
    end

    always_comb begin
        if (tx_busy)
            txd_o = tx_frame[tx_idx];
        else
            txd_o = 1'b1;
    end

    assign tx_full_o = (tx_count == 3'd4);

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rx_s1;
    logic       rx_s2;
    logic       rx_busy;
    logic [3:0] rx_idx;     // 0 = start, 1..8 = data, 9 = stop
    logic [5:0] rx_cnt;
    logic [7:0] rx_sh;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;

    logic       rx_push;
    logic       rx_pop;

    assign rx_pop  = rx_rd_i;
    assign rx_push = rx_busy && (rx_cnt == 6'd31) && (rx_idx == 4'd9) && (rx_count != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1     <= 1'b1;
            rx_s2     <= 1'b1;
            rx_busy   <= 1'b0;
            rx_idx    <= 4'd0;
            rx_cnt    <= 6'd0;
            rx_sh     <= 8'd0;
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (!rx_busy) begin
                if (!rx_s2) begin
                    rx_busy <= 1'b1;
                    rx_idx  <= 4'd0;
                    rx_cnt  <= 6'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 6'd1;   // wraps 63 -> 0
                if (rx_cnt == 6'd31) begin
                    if (rx_idx >= 4'd1 && rx_idx <= 4'd8)
                        rx_sh[rx_idx - 4'd1] <= rx_s2;
                    if (rx_idx == 4'd9)
                        rx_busy <= 1'b0;
                end
                if (rx_cnt == 6'd63)
                    rx_idx <= rx_idx + 4'd1;
            end

            if (rx_push) begin
                rx_mem[rx_wr_ptr] <= rx_sh;
                rx_wr_ptr         <= rx_wr_ptr + 2'd1;
            end

            if (rx_pop && rx_count != 3'd0)
                rx_rd_ptr <= rx_rd_ptr + 2'd1;

            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, (rx_pop && rx_count != 3'd0)};
        end
    end

    assign rx_data_o  = rx_mem[rx_rd_ptr];
    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);

endmodule
