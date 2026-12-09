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
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    logic       tx_busy;
    logic [5:0] tx_bcnt;
    logic [3:0] tx_bit;
    logic [9:0] tx_sr;

    logic tx_start;
    logic tx_push;

    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = tx_busy ? tx_sr[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_bcnt <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sr   <= 10'h3FF;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start) begin
                tx_rp   <= tx_rp + 2'd1;
                tx_busy <= 1'b1;
                tx_bcnt <= 6'd0;
                tx_bit  <= 4'd0;
                tx_sr   <= {1'b1, tx_mem[tx_rp], 1'b0};
            end else if (tx_busy) begin
                tx_bcnt <= tx_bcnt + 6'd1;
                if (tx_bcnt == 6'd63) begin
                    tx_bcnt <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        tx_sr  <= {1'b1, tx_sr[9:1]};
                    end
                end
            end
            case ({tx_push, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic rx_s1, rx_s2;

    logic       rx_busy;
    logic [5:0] rx_bcnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sr;

    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_store;
    logic       rx_push;
    logic       rx_pop;

    assign rx_push    = rx_store && (rx_cnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_comb begin
        rx_store = 1'b0;
        if (rx_busy && rx_bit == 4'd9 && rx_bcnt == 6'd63)
            rx_store = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1   <= 1'b1;
            rx_s2   <= 1'b1;
            rx_busy <= 1'b0;
            rx_bcnt <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sr   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (!rx_busy) begin
                if (!rx_s2) begin
                    rx_busy <= 1'b1;
                    rx_bcnt <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_bit == 4'd0) begin
                    if (rx_bcnt == 6'd31) begin
                        rx_bcnt <= 6'd0;
                        if (rx_s2) rx_busy <= 1'b0;
                        else       rx_bit  <= 4'd1;
                    end else begin
                        rx_bcnt <= rx_bcnt + 6'd1;
                    end
                end else begin
                    if (rx_bcnt == 6'd63) begin
                        rx_bcnt <= 6'd0;
                        if (rx_bit == 4'd9) begin
                            rx_busy <= 1'b0;
                        end else begin
                            rx_sr  <= {rx_s2, rx_sr[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end else begin
                        rx_bcnt <= rx_bcnt + 6'd1;
                    end
                end
            end

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sr;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;

            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
