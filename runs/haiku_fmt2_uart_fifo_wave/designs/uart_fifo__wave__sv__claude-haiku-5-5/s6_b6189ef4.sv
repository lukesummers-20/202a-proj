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

    // ---------------- Transmit path ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_clk;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       tx_wr_ok;
    logic       tx_start;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_wr_ok  = tx_wr_i && !tx_full_o;
    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            txd_o   <= 1'b1;
            tx_clk  <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
        end else begin
            if (tx_wr_ok) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_wr_ok && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_ok && tx_start)
                tx_cnt <= tx_cnt - 3'd1;
            if (tx_start)
                tx_rp <= tx_rp + 2'd1;

            if (!tx_busy) begin
                txd_o <= 1'b1;
                if (tx_start) begin
                    tx_busy <= 1'b1;
                    txd_o   <= 1'b0;
                    tx_clk  <= 6'd0;
                    tx_bit  <= 4'd0;
                    tx_sh   <= tx_mem[tx_rp];
                end
            end else if (tx_clk == 6'd63) begin
                tx_clk <= 6'd0;
                if (tx_bit == 4'd9) begin
                    tx_busy <= 1'b0;
                end else begin
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit < 4'd8) begin
                        txd_o <= tx_sh[0];
                        tx_sh <= tx_sh >> 1;
                    end else begin
                        txd_o <= 1'b1;
                    end
                end
            end else begin
                tx_clk <= tx_clk + 6'd1;
            end
        end
    end

    // ---------------- Receive path ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_busy;
    logic [5:0] rx_clk;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rxd_q;
    logic       rx_samp;
    logic       rx_push;
    logic       rx_pop;

    assign rx_samp  = rx_busy && (rx_clk == 6'd31);
    assign rx_push  = rx_samp && (rx_bit == 4'd9) && rxd_i && (rx_cnt != 3'd4);
    assign rx_pop   = rx_rd_i && (rx_cnt != 3'd0);

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
            rx_busy <= 1'b0;
            rx_clk  <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
            rxd_q   <= 1'b1;
        end else begin
            rxd_q <= rxd_i;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            if (!rx_busy) begin
                if (rxd_q && !rxd_i) begin
                    rx_busy <= 1'b1;
                    rx_clk  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                rx_clk <= rx_clk + 6'd1;
                if (rx_clk == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        if (rxd_i)
                            rx_busy <= 1'b0;   // false start
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                    end
                    if (rx_bit == 4'd9)
                        rx_busy <= 1'b0;
                    else
                        rx_bit <= rx_bit + 4'd1;
                end
            end
        end
    end

endmodule
