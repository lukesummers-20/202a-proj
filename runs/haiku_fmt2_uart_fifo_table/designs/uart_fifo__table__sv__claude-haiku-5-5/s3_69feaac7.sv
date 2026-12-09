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
    logic [7:0] txmem [4];
    logic [1:0] txwp;
    logic [1:0] txrp;
    logic [2:0] txcnt;

    logic       tx_busy;
    logic [5:0] tx_cyc;
    logic [3:0] tx_idx;
    logic [9:0] tx_frame;

    logic       tx_start;
    logic       tx_push;
    logic       tx_pop;

    assign tx_start = !tx_busy && !cts_i && (txcnt != 3'd0);
    assign tx_pop   = tx_start;
    assign tx_push  = tx_wr_i && (txcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            tx_busy <= 1'b0;
            tx_cyc  <= 6'd0;
            tx_idx  <= 4'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp <= txwp + 2'd1;
            end
            if (tx_pop) begin
                txrp <= txrp + 2'd1;
            end
            if (tx_push && !tx_pop)
                txcnt <= txcnt + 3'd1;
            else if (tx_pop && !tx_push)
                txcnt <= txcnt - 3'd1;

            if (tx_start) begin
                tx_busy  <= 1'b1;
                tx_cyc   <= 6'd0;
                tx_idx   <= 4'd0;
                tx_frame <= {1'b1, txmem[txrp], 1'b0};
            end else if (tx_busy) begin
                if (tx_cyc == 6'd63) begin
                    tx_cyc <= 6'd0;
                    if (tx_idx == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_idx <= tx_idx + 4'd1;
                end else begin
                    tx_cyc <= tx_cyc + 6'd1;
                end
            end
        end
    end

    always_comb begin
        if (tx_busy)
            txd_o = tx_frame[tx_idx];
        else
            txd_o = 1'b1;
    end

    assign tx_full_o = (txcnt == 3'd4);

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic rxd_s1;
    logic rxd_s;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s  <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s  <= rxd_s1;
        end
    end

    logic       rx_busy;
    logic [5:0] rx_cyc;
    logic [3:0] rx_idx;
    logic [7:0] rx_sh;

    logic       rx_start;
    logic       rx_push;

    assign rx_start = !rx_busy && !rxd_s;
    assign rx_push  = rx_busy && (rx_idx == 4'd9) && (rx_cyc == 6'd31);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy <= 1'b0;
            rx_cyc  <= 6'd0;
            rx_idx  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            if (rx_start) begin
                rx_busy <= 1'b1;
                rx_cyc  <= 6'd0;
                rx_idx  <= 4'd0;
            end else if (rx_busy) begin
                if (rx_idx == 4'd9 && rx_cyc == 6'd31) begin
                    rx_busy <= 1'b0;
                end
                if (rx_cyc == 6'd63) begin
                    rx_cyc <= 6'd0;
                    rx_idx <= rx_idx + 4'd1;
                end else begin
                    rx_cyc <= rx_cyc + 6'd1;
                end
                if (rx_cyc == 6'd31 && rx_idx >= 4'd1 && rx_idx <= 4'd8) begin
                    rx_sh <= {rxd_s, rx_sh[7:1]};
                end
            end
        end
    end

    logic [7:0] rxmem [4];
    logic [1:0] rxwp;
    logic [1:0] rxrp;
    logic [2:0] rxcnt;

    logic       rx_pop;
    logic       rx_store;

    assign rx_pop   = rx_rd_i && (rxcnt != 3'd0);
    assign rx_store = rx_push && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
        end else begin
            if (rx_store) begin
                rxmem[rxwp] <= rx_sh;
                rxwp <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            if (rx_store && !rx_pop)
                rxcnt <= rxcnt + 3'd1;
            else if (rx_pop && !rx_store)
                rxcnt <= rxcnt - 3'd1;
        end
    end

    assign rx_data_o  = rxmem[rxrp];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

endmodule
