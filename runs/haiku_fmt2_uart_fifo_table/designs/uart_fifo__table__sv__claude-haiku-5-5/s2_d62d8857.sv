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
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [3:0] tx_bit;
    logic [5:0] tx_cyc;
    logic [9:0] tx_frame;
    logic       tx_start;

    always_comb begin
        tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            txmem[tx_wp] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_busy  <= 1'b0;
            tx_bit   <= 4'd0;
            tx_cyc   <= 6'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start) begin
                tx_frame <= {1'b1, txmem[tx_rp], 1'b0};
                tx_rp    <= tx_rp + 2'd1;
                tx_busy  <= 1'b1;
                tx_bit   <= 4'd0;
                tx_cyc   <= 6'd0;
            end else if (tx_busy) begin
                if (tx_cyc == 6'd63) begin
                    tx_cyc <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                    end
                end else begin
                    tx_cyc <= tx_cyc + 6'd1;
                end
            end
            tx_cnt <= tx_cnt + {2'b00, tx_wr_i} - {2'b00, tx_start};
        end
    end

    always_comb begin
        txd_o     = tx_busy ? tx_frame[tx_bit] : 1'b1;
        tx_full_o = (tx_cnt == 3'd4);
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxd_s1, rxd_s;
    logic       rx_busy;
    logic [3:0] rx_bit;
    logic [5:0] rx_cyc;
    logic [7:0] rx_sh;
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push;
    logic       rx_pop;

    always_comb begin
        rx_push = rx_busy && (rx_bit == 4'd9) && (rx_cyc == 6'd31) && rxd_s && (rx_cnt < 3'd4);
        rx_pop  = rx_rd_i && (rx_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s  <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s  <= rxd_s1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_bit  <= 4'd0;
            rx_cyc  <= 6'd0;
            rx_sh   <= 8'd0;
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
        end else begin
            if (!rx_busy) begin
                if (!rxd_s) begin
                    rx_busy <= 1'b1;
                    rx_bit  <= 4'd0;
                    rx_cyc  <= 6'd0;
                end
            end else begin
                rx_cyc <= rx_cyc + 6'd1;
                if (rx_cyc == 6'd63) begin
                    rx_bit <= rx_bit + 4'd1;
                end
                if (rx_cyc == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit check: abort on false start
                        if (rxd_s) rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh[rx_bit - 4'd1] <= rxd_s;
                    end else begin
                        // stop bit (bit 9): frame complete
                        rx_busy <= 1'b0;
                    end
                end
            end

            if (rx_push) begin
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};
        end
    end

    always_ff @(posedge clk) begin
        if (rx_push) begin
            rxmem[rx_wp] <= rx_sh;
        end
    end

    always_comb begin
        rx_data_o  = rxmem[rx_rp];
        rx_empty_o = (rx_cnt == 3'd0);
        rts_o      = (rx_cnt == 3'd4);
    end

endmodule
