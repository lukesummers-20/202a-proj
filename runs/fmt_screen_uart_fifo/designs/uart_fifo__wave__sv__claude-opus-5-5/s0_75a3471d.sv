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

    // ---------------- synchronizers ----------------
    logic cts_s1, cts_s;
    logic rx_s1, rx_s2, rx_s3;

    always_ff @(posedge clk) begin
        if (rst) begin
            cts_s1 <= 1'b1;
            cts_s  <= 1'b1;
            rx_s1  <= 1'b1;
            rx_s2  <= 1'b1;
            rx_s3  <= 1'b1;
        end else begin
            cts_s1 <= cts_i;
            cts_s  <= cts_s1;
            rx_s1  <= rxd_i;
            rx_s2  <= rx_s1;
            rx_s3  <= rx_s2;
        end
    end

    // ---------------- TX FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_pop;

    // ---------------- TX engine ----------------
    logic       tx_busy;
    logic [5:0] tx_tmr;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       tx_finishing;

    always_comb begin
        tx_finishing = tx_busy && (tx_tmr == 6'd0) && (tx_bit == 4'd9);
        tx_pop       = (!tx_busy || tx_finishing) && (tx_cnt != 3'd0) && !cts_s;
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= '0;
            tx_rp  <= '0;
            tx_cnt <= '0;
        end else begin
            if (tx_wr_i && tx_cnt != 3'd4) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_i && tx_cnt != 3'd4, tx_pop})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy <= 1'b0;
            tx_tmr  <= '0;
            tx_bit  <= '0;
            tx_sh   <= '1;
            txd_o   <= 1'b1;
        end else begin
            if (tx_pop) begin
                tx_busy <= 1'b1;
                tx_tmr  <= 6'd63;
                tx_bit  <= 4'd0;
                tx_sh   <= {1'b1, tx_mem[tx_rp]};
                txd_o   <= 1'b0;
            end else if (tx_busy) begin
                if (tx_tmr == 6'd0) begin
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[8:1]};
                        tx_tmr <= 6'd63;
                    end
                end else begin
                    tx_tmr <= tx_tmr - 6'd1;
                end
            end else begin
                txd_o <= 1'b1;
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push;
    logic [7:0] rx_byte;
    logic       rx_pop;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= '0;
            rx_rp  <= '0;
            rx_cnt <= '0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_byte;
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

    // ---------------- RX engine ----------------
    logic       rx_busy;
    logic [5:0] rx_tmr;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    always_comb begin
        rx_push = rx_busy && (rx_tmr == 6'd0) && (rx_bit == 4'd9) &&
                  rx_s2 && (rx_cnt != 3'd4);
        rx_byte = rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_tmr  <= '0;
            rx_bit  <= '0;
            rx_sh   <= '0;
        end else begin
            if (!rx_busy) begin
                if (rx_s3 && !rx_s2) begin
                    rx_busy <= 1'b1;
                    rx_tmr  <= 6'd31;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_tmr == 6'd0) begin
                    rx_tmr <= 6'd63;
                    if (rx_bit == 4'd0) begin
                        if (rx_s2) rx_busy <= 1'b0;   // false start
                        rx_bit <= 4'd1;
                    end else if (rx_bit == 4'd9) begin
                        rx_busy <= 1'b0;
                    end else begin
                        rx_sh  <= {rx_s2, rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                    end
                end else begin
                    rx_tmr <= rx_tmr - 6'd1;
                end
            end
        end
    end

endmodule
