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

    // ---------------- TX FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    // ---------------- TX shifter ----------------
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bitn;
    logic [9:0] tx_sh;

    logic tx_start, tx_push;
    assign tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_push  = tx_wr_i && (tx_cnt != 3'd4);

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = !tx_busy | tx_sh[0];

    always_ff @(posedge clk) begin
        if (tx_push) begin
            tx_mem[tx_wp] <= tx_data_i;
        end
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_bitn <= 4'd0;
            tx_sh   <= 10'h3FF;
        end else begin
            if (tx_push) tx_wp <= tx_wp + 2'd1;
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_start})
                2'b10: tx_cnt <= tx_cnt + 3'd1;
                2'b01: tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase

            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_tick <= 6'd0;
                tx_bitn <= 4'd0;
                tx_sh   <= {1'b1, tx_mem[tx_rp], 1'b0};
            end else if (tx_busy) begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    if (tx_bitn == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bitn <= tx_bitn + 4'd1;
                        tx_sh   <= {1'b1, tx_sh[9:1]};
                    end
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    // ---------------- RX receiver ----------------
    logic       rx_s;
    logic       rx_busy;
    logic [5:0] rx_tick;
    logic [3:0] rx_bitn;
    logic [7:0] rx_sh;
    logic       rx_sample;
    logic       rx_push, rx_pop;
    logic [7:0] rx_byte;

    assign rx_sample = rx_busy &&
                       (rx_tick == ((rx_bitn == 4'd0) ? 6'd31 : 6'd63));
    assign rx_byte   = rx_sh;
    assign rx_push   = rx_sample && (rx_bitn == 4'd9) && (rx_cnt != 3'd4);
    assign rx_pop    = rx_rd_i && (rx_cnt != 3'd0);

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rx_push) begin
            rx_mem[rx_wp] <= rx_byte;
        end
        if (rst) begin
            rx_s    <= 1'b1;
            rx_busy <= 1'b0;
            rx_tick <= 6'd0;
            rx_bitn <= 4'd0;
            rx_sh   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            rx_s <= rxd_i;

            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)  rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10: rx_cnt <= rx_cnt + 3'd1;
                2'b01: rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase

            if (!rx_busy) begin
                if (!rx_s) begin
                    rx_busy <= 1'b1;
                    rx_tick <= 6'd0;
                    rx_bitn <= 4'd0;
                end
            end else begin
                if (rx_sample) begin
                    rx_tick <= 6'd0;
                    if (rx_bitn == 4'd0) begin
                        rx_bitn <= 4'd1;
                    end else if (rx_bitn == 4'd9) begin
                        rx_busy <= 1'b0;
                        rx_bitn <= 4'd0;
                    end else begin
                        rx_sh   <= {rx_s, rx_sh[7:1]};
                        rx_bitn <= rx_bitn + 4'd1;
                    end
                end else begin
                    rx_tick <= rx_tick + 6'd1;
                end
            end
        end
    end

endmodule
