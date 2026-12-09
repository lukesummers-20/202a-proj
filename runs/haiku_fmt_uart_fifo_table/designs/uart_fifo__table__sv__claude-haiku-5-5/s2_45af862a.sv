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

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txm [0:3];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    // ---------------- Transmit engine ----------------
    logic       tx_busy;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [9:0] tx_frame;
    logic       txd_r;
    logic       tx_start;

    assign tx_start  = !tx_busy && !cts_i && (txcnt != 3'd0);
    assign tx_full_o = (txcnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            tx_busy <= 1'b0;
            tx_cyc  <= 6'd0;
            tx_bit  <= 4'd0;
            tx_frame <= 10'h3FF;
            txd_r   <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txm[txwp] <= tx_data_i;
                txwp      <= txwp + 2'd1;
            end

            if (tx_start) begin
                txrp     <= txrp + 2'd1;
                tx_frame <= {1'b1, txm[txrp], 1'b0};
                tx_busy  <= 1'b1;
                tx_cyc   <= 6'd0;
                tx_bit   <= 4'd0;
                txd_r    <= 1'b0;
            end else if (tx_busy) begin
                if (tx_cyc == 6'd63) begin
                    tx_cyc <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_r   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_r  <= tx_frame[tx_bit + 4'd1];
                    end
                end else begin
                    tx_cyc <= tx_cyc + 6'd1;
                end
            end

            txcnt <= txcnt + {2'b00, tx_wr_i} - {2'b00, tx_start};
        end
    end

    // ---------------- Receive synchronizer ----------------
    logic rx_s1, rx_s2;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1 <= 1'b1;
            rx_s2 <= 1'b1;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;
        end
    end

    // ---------------- Receive engine ----------------
    logic       rx_busy;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    always_comb begin
        rx_push = 1'b0;
        if (rx_busy && rx_cyc == 6'd31 && rx_bit == 4'd9)
            rx_push = 1'b1;
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rx_wr_ok;
    logic       rx_rd_ok;

    assign rx_wr_ok  = rx_push && (rxcnt != 3'd4);
    assign rx_rd_ok  = rx_rd_i && (rxcnt != 3'd0);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxm[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_cyc  <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
            rxwp    <= 2'd0;
            rxrp    <= 2'd0;
            rxcnt   <= 3'd0;
        end else begin
            if (!rx_busy) begin
                if (!rx_s2) begin
                    rx_busy <= 1'b1;
                    rx_cyc  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_cyc == 6'd63) begin
                    rx_cyc <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_cyc <= rx_cyc + 6'd1;
                end

                if (rx_cyc == 6'd31) begin
                    if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                        rx_sh[rx_bit - 4'd1] <= rx_s2;
                    if (rx_bit == 4'd9)
                        rx_busy <= 1'b0;
                end
            end

            if (rx_wr_ok) begin
                rxm[rxwp] <= rx_sh;
                rxwp      <= rxwp + 2'd1;
            end
            if (rx_rd_ok)
                rxrp <= rxrp + 2'd1;

            rxcnt <= rxcnt + {2'b00, rx_wr_ok} - {2'b00, rx_rd_ok};
        end
    end

endmodule
