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

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] tx_rp, tx_wp;
    logic [2:0] tx_cnt;

    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_shift;

    logic tx_start, tx_wr_ok;
    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_wr_ok  = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_rp    <= '0;
            tx_wp    <= '0;
            tx_cnt   <= '0;
            tx_busy  <= 1'b0;
            tx_tick  <= '0;
            tx_bit   <= '0;
            tx_shift <= '0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_wr_ok) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_ok, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            if (tx_start) begin
                tx_busy  <= 1'b1;
                tx_tick  <= '0;
                tx_bit   <= '0;
                tx_shift <= txmem[tx_rp];
                txd_o    <= 1'b0;
            end else if (tx_busy) begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit < 4'd8) begin
                            txd_o    <= tx_shift[0];
                            tx_shift <= {1'b0, tx_shift[7:1]};
                        end else begin
                            txd_o <= 1'b1;
                        end
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rx_rp, rx_wp;
    logic [2:0] rx_cnt;

    logic       rx_s1, rx_s2;
    logic       rx_busy;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_shift;
    logic       rx_push;
    logic [7:0] rx_byte;

    assign rx_byte = rx_shift;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_busy  <= 1'b0;
            rx_tick  <= '0;
            rx_bit   <= '0;
            rx_shift <= '0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;
            if (!rx_busy) begin
                if (!rx_s2) begin
                    rx_busy <= 1'b1;
                    rx_tick <= '0;
                    rx_bit  <= '0;
                end
            end else begin
                if (rx_tick == ((rx_bit == 4'd0) ? 6'd31 : 6'd63)) begin
                    rx_tick <= '0;
                    rx_bit  <= rx_bit + 4'd1;
                    if (rx_bit == 4'd0) begin
                        if (rx_s2) rx_busy <= 1'b0; // false start
                    end else if (rx_bit == 4'd9) begin
                        rx_busy <= 1'b0;
                    end else begin
                        rx_shift <= {rx_s2, rx_shift[7:1]};
                    end
                end else begin
                    rx_tick <= rx_tick + 6'd1;
                end
            end
        end
    end

    assign rx_push = rx_busy && (rx_bit == 4'd9) && (rx_tick == 6'd63);

    logic rx_push_ok;
    assign rx_push_ok = rx_push && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rp  <= '0;
            rx_wp  <= '0;
            rx_cnt <= '0;
        end else begin
            if (rx_push_ok) begin
                rxmem[rx_wp] <= rx_byte;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_rd_i) rx_rp <= rx_rp + 2'd1;
            case ({rx_push_ok, rx_rd_i})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

    assign rx_data_o  = rxmem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

endmodule
