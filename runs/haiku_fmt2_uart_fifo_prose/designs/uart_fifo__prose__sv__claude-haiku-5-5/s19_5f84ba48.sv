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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [3:0] tx_bit;
    logic [5:0] tx_tmr;
    logic [7:0] tx_sh;
    logic       tx_start;
    logic       tx_wr_ok;
    logic       tx_txd;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_wr_ok  = tx_wr_i && (tx_cnt != 3'd4);

    always_comb begin
        case (tx_bit)
            4'd0:    tx_txd = 1'b0;
            4'd1:    tx_txd = tx_sh[0];
            4'd2:    tx_txd = tx_sh[1];
            4'd3:    tx_txd = tx_sh[2];
            4'd4:    tx_txd = tx_sh[3];
            4'd5:    tx_txd = tx_sh[4];
            4'd6:    tx_txd = tx_sh[5];
            4'd7:    tx_txd = tx_sh[6];
            4'd8:    tx_txd = tx_sh[7];
            default: tx_txd = 1'b1;
        endcase
    end

    assign txd_o = tx_busy ? tx_txd : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_bit  <= 4'd0;
            tx_tmr  <= 6'd0;
            tx_sh   <= 8'd0;
        end else begin
            if (tx_busy) begin
                if (tx_tmr == 6'd63) begin
                    tx_tmr <= 6'd0;
                    if (tx_bit == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end else begin
                    tx_tmr <= tx_tmr + 6'd1;
                end
            end else if (tx_start) begin
                tx_busy <= 1'b1;
                tx_bit  <= 4'd0;
                tx_tmr  <= 6'd0;
                tx_sh   <= tx_mem[tx_rp];
                tx_rp   <= tx_rp + 2'd1;
            end

            if (tx_wr_ok) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end

            case ({tx_wr_ok, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    logic       rxq;
    logic       rx_busy;
    logic [3:0] rx_bit;
    logic [5:0] rx_tmr;
    logic [7:0] rx_sh;
    logic       rx_push;
    logic       rx_pop;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    assign rx_push = rx_busy && (rx_tmr == 6'd31) && (rx_bit == 4'd9) && rxq && (rx_cnt != 3'd4);
    assign rx_pop  = rx_rd_i && (rx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxq     <= 1'b1;
            rx_busy <= 1'b0;
            rx_bit  <= 4'd0;
            rx_tmr  <= 6'd0;
            rx_sh   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            rxq <= rxd_i;

            if (!rx_busy) begin
                if (!rxq) begin
                    rx_busy <= 1'b1;
                    rx_bit  <= 4'd0;
                    rx_tmr  <= 6'd0;
                end
            end else begin
                if (rx_tmr == 6'd63) begin
                    rx_tmr <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_tmr <= rx_tmr + 6'd1;
                end

                if (rx_tmr == 6'd31) begin
                    case (rx_bit)
                        4'd0: begin
                            if (rxq) rx_busy <= 1'b0; // false start
                        end
                        4'd1, 4'd2, 4'd3, 4'd4,
                        4'd5, 4'd6, 4'd7, 4'd8: begin
                            rx_sh <= {rxq, rx_sh[7:1]};
                        end
                        default: begin
                            rx_busy <= 1'b0; // stop bit sampled
                        end
                    endcase
                end
            end

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end

            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            case ({rx_push, rx_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
