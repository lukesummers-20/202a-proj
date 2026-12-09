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
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       tx_busy;
    logic [3:0] tx_bit;
    logic [5:0] tx_clk;
    logic [9:0] tx_sh;

    logic start_tx;
    logic push_tx;
    logic pop_tx;

    assign push_tx  = tx_wr_i;
    assign start_tx = !tx_busy && !cts_i && (txcnt != 3'd0);
    assign pop_tx   = start_tx;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp    <= 2'd0;
            txrp    <= 2'd0;
            txcnt   <= 3'd0;
            tx_busy <= 1'b0;
            tx_bit  <= 4'd0;
            tx_clk  <= 6'd0;
            tx_sh   <= 10'h3FF;
        end else begin
            if (push_tx) begin
                txmem[txwp] <= tx_data_i;
                txwp        <= txwp + 2'd1;
            end
            if (pop_tx) begin
                txrp <= txrp + 2'd1;
            end
            txcnt <= txcnt + {2'd0, push_tx} - {2'd0, pop_tx};

            if (start_tx) begin
                tx_busy <= 1'b1;
                tx_sh   <= {1'b1, txmem[txrp], 1'b0};
                tx_clk  <= 6'd0;
                tx_bit  <= 4'd0;
            end else if (tx_busy) begin
                if (tx_clk == 6'd63) begin
                    tx_clk <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                    end
                end else begin
                    tx_clk <= tx_clk + 6'd1;
                end
            end
        end
    end

    always_comb begin
        txd_o     = tx_busy ? tx_sh[tx_bit] : 1'b1;
        tx_full_o = (txcnt == 3'd4);
    end

    // ---------------- Receive side ----------------
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_RUN = 1'b1} rx_state_t;

    logic       rxs1, rxs2;
    rx_state_t  rx_state;
    logic [5:0] rx_clk;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;

    logic push_rx;
    logic pop_rx;

    assign pop_rx  = rx_rd_i;
    assign push_rx = (rx_state == RX_RUN) && (rx_clk == 6'd31) &&
                     (rx_bit == 4'd9) && (rxcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1     <= 1'b1;
            rxs2     <= 1'b1;
            rx_state <= RX_IDLE;
            rx_clk   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rxwp     <= 2'd0;
            rxrp     <= 2'd0;
            rxcnt    <= 3'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;

            // FIFO
            if (push_rx) begin
                rxmem[rxwp] <= rx_sh;
                rxwp        <= rxwp + 2'd1;
            end
            if (pop_rx) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'd0, push_rx} - {2'd0, pop_rx};

            // Frame reception
            case (rx_state)
                RX_IDLE: begin
                    if (!rxs2) begin
                        rx_state <= RX_RUN;
                        rx_clk   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_RUN: begin
                    rx_clk <= rx_clk + 6'd1;
                    if (rx_clk == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            if (rxs2) rx_state <= RX_IDLE; // false start
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh <= {rxs2, rx_sh[7:1]};
                        end
                    end
                    if (rx_clk == 6'd31 && rx_bit == 4'd9) rx_state <= RX_IDLE; if (rx_clk == 6'd63) begin
                        if (rx_bit == 4'd9) begin
                            rx_state <= RX_IDLE;
                        end else begin
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    always_comb begin
        rx_data_o   = rxmem[rxrp];
        rx_empty_o  = (rxcnt == 3'd0);
        rts_o       = (rxcnt == 3'd4);
    end

endmodule
