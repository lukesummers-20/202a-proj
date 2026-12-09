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
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       tx_start;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_start  = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            txd_o   <= 1'b1;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start)
                tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + {2'b0, tx_wr_i} - {2'b0, tx_start};

            if (tx_start) begin
                tx_busy <= 1'b1;
                txd_o   <= 1'b0;          // start bit
                tx_tick <= 6'd0;
                tx_bit  <= 4'd0;
                tx_sh   <= tx_mem[tx_rp];
            end else if (tx_busy) begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit <= 4'd7) begin
                        txd_o <= tx_sh[0];          // data bits 0..7
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end else if (tx_bit == 4'd8) begin
                        txd_o <= 1'b1;              // stop bit
                    end else begin
                        tx_busy <= 1'b0;            // frame complete
                        txd_o   <= 1'b1;
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic rxd_s1, rxd_s2, rxd_prev;
    logic       rx_busy;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_start;
    logic       rx_push;

    assign rx_start = !rx_busy && rxd_prev && !rxd_s2;
    assign rx_push  = rx_busy && (rx_tick == 6'd31) && (rx_bit == 4'd9) &&
                      rxd_s2 && (rx_cnt != 3'd4);

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    // Input synchronizer (not reset; tracks rxd_i continuously)
    always_ff @(posedge clk) begin
        rxd_s1  <= rxd_i;
        rxd_s2  <= rxd_s1;
        rxd_prev <= rxd_s2;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_tick <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_rd_i)
                rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b0, rx_push} - {2'b0, rx_rd_i};

            if (rx_start) begin
                rx_busy <= 1'b1;
                rx_tick <= 6'd0;
                rx_bit  <= 4'd0;
            end else if (rx_busy) begin
                rx_tick <= rx_tick + 6'd1;
                if (rx_tick == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        if (rxd_s2)             // false start bit
                            rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_s2, rx_sh[7:1]};
                    end else begin
                        rx_busy <= 1'b0;        // stop bit sampled
                    end
                end
                if (rx_tick == 6'd63)
                    rx_bit <= rx_bit + 4'd1;
            end
        end
    end

endmodule
