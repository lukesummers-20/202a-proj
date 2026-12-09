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
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;

    // ---------------- Transmit frame engine ----------------
    logic       tx_busy;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bitn;
    logic [9:0] tx_sh;

    logic tx_start;
    logic tx_push;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_start  = !tx_busy && !cts_i && (txcnt != 3'd0);
    assign tx_push   = tx_wr_i;

    always_comb begin
        if (tx_busy) txd_o = tx_sh[0];
        else         txd_o = 1'b1;
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    // ---------------- Receive frame engine ----------------
    logic [1:0] rx_sync;
    logic       rx_busy;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bitn;
    logic [7:0] rx_sh;

    logic rx_push;
    logic rx_pop;

    assign rx_push = rx_busy && (rx_cyc == 6'd31) && (rx_bitn == 4'd9) && (rxcnt < 3'd4);
    assign rx_pop  = rx_rd_i && (rxcnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp      <= 2'd0;
            txrp      <= 2'd0;
            txcnt     <= 3'd0;
            tx_busy   <= 1'b0;
            tx_cyc    <= 6'd0;
            tx_bitn   <= 4'd0;
            tx_sh     <= 10'h3FF;
            rxwp      <= 2'd0;
            rxrp      <= 2'd0;
            rxcnt     <= 3'd0;
            rx_sync   <= 2'b11;
            rx_busy   <= 1'b0;
            rx_cyc    <= 6'd0;
            rx_bitn   <= 4'd0;
            rx_sh     <= 8'd0;
        end else begin
            // ---- transmit FIFO write ----
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end

            // ---- transmit frame ----
            if (tx_start) begin
                tx_sh   <= {1'b1, txmem[txrp], 1'b0};
                txrp    <= txrp + 2'd1;
                tx_busy <= 1'b1;
                tx_cyc  <= 6'd0;
                tx_bitn <= 4'd0;
            end else if (tx_busy) begin
                if (tx_cyc == 6'd63) begin
                    tx_cyc <= 6'd0;
                    if (tx_bitn == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bitn <= tx_bitn + 4'd1;
                        tx_sh   <= {1'b1, tx_sh[9:1]};
                    end
                end else begin
                    tx_cyc <= tx_cyc + 6'd1;
                end
            end

            // ---- transmit FIFO count ----
            case ({tx_push, tx_start})
                2'b10:   txcnt <= txcnt + 3'd1;
                2'b01:   txcnt <= txcnt - 3'd1;
                default: txcnt <= txcnt;
            endcase

            // ---- receive input synchroniser ----
            rx_sync <= {rx_sync[0], rxd_i};

            // ---- receive frame ----
            if (!rx_busy) begin
                if (rx_sync[1] == 1'b0) begin
                    rx_busy <= 1'b1;
                    rx_cyc  <= 6'd0;
                    rx_bitn <= 4'd0;
                end
            end else begin
                rx_cyc <= rx_cyc + 6'd1;
                if (rx_cyc == 6'd31) begin
                    if (rx_bitn >= 4'd1 && rx_bitn <= 4'd8)
                        rx_sh <= {rx_sync[1], rx_sh[7:1]};
                    if (rx_bitn == 4'd9)
                        rx_busy <= 1'b0;
                end else if (rx_cyc == 6'd63) begin
                    rx_bitn <= rx_bitn + 4'd1;
                end
            end

            // ---- receive FIFO write / read ----
            if (rx_push) begin
                rxmem[rxwp] <= rx_sh;
                rxwp        <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end

            case ({rx_push, rx_pop})
                2'b10:   rxcnt <= rxcnt + 3'd1;
                2'b01:   rxcnt <= rxcnt - 3'd1;
                default: rxcnt <= rxcnt;
            endcase
        end
    end

endmodule
