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
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_idx;
    logic [7:0] tx_sh;
    logic       tx_pop;

    assign tx_pop     = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o  = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_idx  <= 4'd0;
            tx_sh   <= 8'd0;
            txd_o   <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_pop) begin
                tx_rp <= tx_rp + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_wr_i} - {2'b00, tx_pop};

            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    txd_o   <= 1'b0;          // start bit
                    tx_tick <= 6'd0;
                    tx_idx  <= 4'd0;
                    tx_sh   <= tx_mem[tx_rp];
                end
            end else if (tx_tick == 6'd63) begin
                tx_tick <= 6'd0;
                if (tx_idx == 4'd9) begin
                    tx_busy <= 1'b0;          // stop bit finished
                    txd_o   <= 1'b1;
                end else begin
                    tx_idx <= tx_idx + 4'd1;
                    if (tx_idx == 4'd8) begin
                        txd_o <= 1'b1;        // stop bit begins
                    end else begin
                        txd_o <= tx_sh[0];    // data bit
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end
                end
            end else begin
                tx_tick <= tx_tick + 6'd1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxs1, rxs;          // synchronized rxd
    logic       rx_busy;
    logic [9:0] rx_cnt;
    logic [7:0] rx_sh;
    logic       rx_push;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    logic       rx_push_ok;

    assign rx_push    = rx_busy && (rx_cnt == 10'd608);   // centre of stop bit
    assign rx_push_ok = rx_push && (rx_count != 3'd4);
    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1    <= 1'b1;
            rxs     <= 1'b1;
        end else begin
            rxs1    <= rxd_i;
            rxs     <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_cnt  <= 10'd0;
            rx_sh   <= 8'd0;
        end else if (!rx_busy) begin
            if (!rxs) begin                   // start bit detected
                rx_busy <= 1'b1;
                rx_cnt  <= 10'd0;
            end
        end else begin
            if (rx_cnt == 10'd608) begin
                rx_busy <= 1'b0;
            end else begin
                rx_cnt <= rx_cnt + 10'd1;
            end
            if (rx_cnt[5:0] == 6'd32) begin   // bit centre
                if (rx_cnt[9:6] == 4'd0) begin
                    if (rxs) rx_busy <= 1'b0; // false start
                end else if (rx_cnt[9:6] != 4'd9) begin
                    rx_sh <= {rxs, rx_sh[7:1]};
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
        end else begin
            if (rx_push_ok) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_rd_i) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_count <= rx_count + {2'b00, rx_push_ok} - {2'b00, rx_rd_i};
        end
    end

endmodule
