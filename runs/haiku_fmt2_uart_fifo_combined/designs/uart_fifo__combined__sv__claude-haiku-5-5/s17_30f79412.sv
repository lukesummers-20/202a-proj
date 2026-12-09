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
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       tx_start;

    always_comb begin
        tx_start = !tx_busy && !cts_i && (tx_cnt != 3'd0);
        tx_full_o = (tx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= '0;
            tx_rp   <= '0;
            tx_cnt  <= '0;
            tx_busy <= 1'b0;
            tx_cyc  <= '0;
            tx_bit  <= '0;
            tx_sh   <= '0;
            txd_o   <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start)
                tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + {2'b00, tx_wr_i} - {2'b00, tx_start};

            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_cyc  <= '0;
                tx_bit  <= '0;
                txd_o   <= 1'b0;             // start bit
                tx_sh   <= txmem[tx_rp];
            end else if (tx_busy) begin
                tx_cyc <= tx_cyc + 6'd1;
                if (tx_cyc == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;     // stop bit finished
                    end else if (tx_bit == 4'd8) begin
                        tx_bit <= 4'd9;
                        txd_o  <= 1'b1;      // stop bit
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_o  <= tx_sh[0];  // data bits LSB first
                        tx_sh  <= tx_sh >> 1;
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs;
    logic       rx_busy;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_sample;
    logic       rx_push;
    logic       rx_pop;

    always_comb begin
        rx_sample  = rx_busy && (rx_cyc == 6'd31);
        rx_push    = rx_sample && (rx_bit == 4'd9) && rxs && (rx_cnt != 3'd4);
        rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
        rx_data_o  = rxmem[rx_rp];
        rx_empty_o = (rx_cnt == 3'd0);
        rts_o      = (rx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1    <= 1'b1;
            rxs     <= 1'b1;
            rx_busy <= 1'b0;
            rx_cyc  <= '0;
            rx_bit  <= '0;
            rx_sh   <= '0;
            rx_wp   <= '0;
            rx_rp   <= '0;
            rx_cnt  <= '0;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;

            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (!rx_busy) begin
                if (!rxs) begin              // falling edge: start bit
                    rx_busy <= 1'b1;
                    rx_cyc  <= '0;
                    rx_bit  <= '0;
                end
            end else begin
                rx_cyc <= rx_cyc + 6'd1;
                if (rx_sample) begin
                    rx_bit <= rx_bit + 4'd1;
                    if (rx_bit == 4'd0) begin
                        if (rxs)             // false start: abandon
                            rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxs, rx_sh[7:1]};
                    end else begin
                        rx_busy <= 1'b0;     // stop bit sampled
                    end
                end
            end
        end
    end

endmodule
