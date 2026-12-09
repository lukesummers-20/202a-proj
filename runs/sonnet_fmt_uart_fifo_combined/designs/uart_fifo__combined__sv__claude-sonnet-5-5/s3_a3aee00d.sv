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
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_byte;
    logic       txd_q;

    logic tx_start, tx_pop, tx_push;
    assign tx_start = !tx_busy && !cts_i && (tx_count != 3'd0);
    assign tx_pop   = tx_start;
    assign tx_push  = tx_wr_i;

    assign txd_o     = txd_q;
    assign tx_full_o = (tx_count == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_count <= 3'd0;
            tx_busy  <= 1'b0;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_byte  <= 8'd0;
            txd_q    <= 1'b1;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_pop})
                2'b10:   tx_count <= tx_count + 3'd1;
                2'b01:   tx_count <= tx_count - 3'd1;
                default: tx_count <= tx_count;
            endcase

            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_cnt  <= 6'd0;
                tx_bit  <= 4'd0;
                tx_byte <= tx_mem[tx_rp];
                txd_q   <= 1'b0;
            end else if (tx_busy) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_q   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit < 4'd8) txd_q <= tx_byte[tx_bit[2:0]];
                        else               txd_q <= 1'b1;
                    end
                end
            end
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_shift;
    logic       sync1, sync2;

    logic rx_store, rx_pop;
    assign rx_pop = rx_rd_i && (rx_count != 3'd0);

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_comb begin
        rx_store = 1'b0;
        if (rx_busy && rx_bit == 4'd9 && rx_cnt == 6'd63 && rx_count < 3'd4)
            rx_store = 1'b1;
    end

    always_ff @(posedge clk) begin
        sync1 <= rxd_i;
        sync2 <= sync1;
        if (rst) begin
            sync1    <= 1'b1;
            sync2    <= 1'b1;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
            rx_busy  <= 1'b0;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_shift <= 8'd0;
        end else begin
            if (rx_store) begin
                rx_mem[rx_wp] <= rx_shift;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_store, rx_pop})
                2'b10:   rx_count <= rx_count + 3'd1;
                2'b01:   rx_count <= rx_count - 3'd1;
                default: rx_count <= rx_count;
            endcase

            if (!rx_busy) begin
                if (!sync2) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_bit == 4'd0) begin
                    if (rx_cnt == 6'd31) begin
                        rx_bit <= 4'd1;
                        rx_cnt <= 6'd0;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd63) begin
                        if (rx_bit == 4'd9) begin
                            rx_busy <= 1'b0;
                        end else begin
                            rx_shift <= {sync2, rx_shift[7:1]};
                            rx_bit   <= rx_bit + 4'd1;
                        end
                    end
                end
            end
        end
    end

endmodule
