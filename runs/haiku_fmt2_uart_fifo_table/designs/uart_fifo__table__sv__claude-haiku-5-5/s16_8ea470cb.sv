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
    // Transmit FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;
    logic       tx_pop;

    // ------------------------------------------------------------------
    // Transmitter state
    // ------------------------------------------------------------------
    logic       tx_busy;
    logic [5:0] tx_cnt;     // clk cycles within current bit (0..63)
    logic [3:0] tx_bit;     // bit index within frame (0..9)
    logic [9:0] tx_frame;   // {stop, data[7:0], start}

    assign tx_pop = !tx_busy && !cts_i && (tx_count != 3'd0);
    assign tx_full_o = (tx_count == 3'd4);
    assign txd_o = tx_busy ? tx_frame[tx_bit] : 1'b1;

    always_ff @(posedge clk) begin
        if (tx_wr_i && tx_count != 3'd4) begin
            tx_mem[tx_wr_ptr] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
        end else begin
            if (tx_wr_i && tx_count != 3'd4)
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
            if (tx_pop)
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
            case ({(tx_wr_i && tx_count != 3'd4), tx_pop})
                2'b10:   tx_count <= tx_count + 3'd1;
                2'b01:   tx_count <= tx_count - 3'd1;
                default: tx_count <= tx_count;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy  <= 1'b0;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy  <= 1'b1;
                    tx_frame <= {1'b1, tx_mem[tx_rd_ptr], 1'b0};
                    tx_cnt   <= 6'd0;
                    tx_bit   <= 4'd0;
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_bit == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive path
    // ------------------------------------------------------------------
    logic       rxs1, rxs2;      // synchronizer
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    // Receive FIFO (4 entries)
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;

    assign rx_push = rx_busy && (rx_cnt == 6'd31) && (rx_bit == 4'd9)
                     && rxs2 && (rx_count != 3'd4);

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rd_ptr];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs2 <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_cnt  <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            if (!rx_busy) begin
                if (!rxs2) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd31) begin
                    if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                        rx_sh[rx_bit[2:0] - 3'd1] <= rxs2;
                    if (rx_bit == 4'd9)
                        rx_busy <= 1'b0;
                end
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rx_push) begin
            rx_mem[rx_wr_ptr] <= rx_sh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
        end else begin
            if (rx_push)
                rx_wr_ptr <= rx_wr_ptr + 2'd1;
            if (rx_rd_i && rx_count != 3'd0)
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
            case ({rx_push, (rx_rd_i && rx_count != 3'd0)})
                2'b10:   rx_count <= rx_count + 3'd1;
                2'b01:   rx_count <= rx_count - 3'd1;
                default: rx_count <= rx_count;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Reset of output flag register
    // ------------------------------------------------------------------
    // tx_full_o, rx_empty_o, rts_o and txd_o are derived combinationally
    // from reset registers, so they are 0/1/0/1 respectively after reset.

endmodule
