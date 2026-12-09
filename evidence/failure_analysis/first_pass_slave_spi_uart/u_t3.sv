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
    // Transmit FIFO
    // ------------------------------------------------------------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;

    // Transmitter state
    logic       tx_busy;
    logic [9:0] tx_sh;
    logic [5:0] tx_c;
    logic [3:0] tx_bit;

    logic       tx_start;
    assign tx_start = !tx_busy && !cts_i && (tx_count != 3'd0);

    assign tx_full_o = (tx_count == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
            tx_busy   <= 1'b0;
            tx_sh     <= 10'h3FF;
            tx_c      <= 6'd0;
            tx_bit    <= 4'd0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr         <= tx_wr_ptr + 2'd1;
            end
            if (tx_start) begin
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
            end
            case ({tx_wr_i, tx_start})
                2'b10: tx_count <= tx_count + 3'd1;
                2'b01: tx_count <= tx_count - 3'd1;
                default: tx_count <= tx_count;
            endcase

            if (tx_busy) begin
                if (tx_c == 6'd63) begin
                    tx_c   <= 6'd0;
                    tx_sh  <= {1'b1, tx_sh[9:1]};
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end
                end else begin
                    tx_c <= tx_c + 6'd1;
                end
            end else if (tx_start) begin
                tx_busy <= 1'b1;
                tx_sh   <= {1'b1, tx_mem[tx_rd_ptr], 1'b0};
                tx_c    <= 6'd0;
                tx_bit  <= 4'd0;
            end
        end
    end

    always_comb begin
        txd_o = tx_busy ? tx_sh[0] : 1'b1;
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic [1:0] rx_sync;
    logic       rx_in;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_sync <= 2'b11;
        end else begin
            rx_sync <= {rx_sync[0], rxd_i};
        end
    end

    assign rx_in = rx_sync[1];

    logic [7:0] rx_mem [4];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;

    logic       rx_busy;
    logic [5:0] rx_c;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic       rx_push;
    assign rx_push = rx_busy && (rx_c == 6'd31) && (rx_bit == 4'd9) && (rx_count != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
            rx_busy   <= 1'b0;
            rx_c      <= 6'd0;
            rx_bit    <= 4'd0;
            rx_sh     <= 8'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wr_ptr] <= rx_sh;
                rx_wr_ptr         <= rx_wr_ptr + 2'd1;
            end
            if (rx_rd_i) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
            end
            case ({rx_push, rx_rd_i})
                2'b10: rx_count <= rx_count + 3'd1;
                2'b01: rx_count <= rx_count - 3'd1;
                default: rx_count <= rx_count;
            endcase

            if (rx_busy) begin
                if (rx_c == 6'd63 || (rx_c == 6'd31 && rx_bit == 4'd9)) begin
                    rx_c   <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                    if (rx_bit == 4'd9) begin
                        rx_busy <= 1'b0;
                    end
                end else begin
                    rx_c <= rx_c + 6'd1;
                end

                if (rx_c == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit must be 0; abort otherwise
                        if (rx_in) begin
                            rx_busy <= 1'b0;
                        end
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rx_in, rx_sh[7:1]};
                    end
                end
            end else if (!rx_in) begin
                rx_busy <= 1'b1;
                rx_c    <= 6'd1;
                rx_bit  <= 4'd0;
            end
        end
    end

    assign rx_data_o  = rx_mem[rx_rd_ptr];
    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);

endmodule
