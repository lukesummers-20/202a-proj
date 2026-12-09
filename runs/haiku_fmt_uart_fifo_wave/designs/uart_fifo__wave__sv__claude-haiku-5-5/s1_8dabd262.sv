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

    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE, RX_BUSY} rx_state_t;

    tx_state_t tx_state;
    rx_state_t rx_state;

    // transmit FIFO
    logic [7:0] txm [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    logic       tx_push, tx_pop, tx_start;

    // transmit frame engine
    logic [5:0] txtick;
    logic [3:0] txbit;
    logic [7:0] txsh;

    // receive synchroniser and frame engine
    logic       rxd_s1, rxd_s2;
    logic [5:0] rxtick;
    logic [3:0] rxbit;
    logic [7:0] rxsh;
    logic       rx_stop_sample;

    // receive FIFO
    logic [7:0] rxm [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rx_push, rx_pop;

    // ---------------- combinational control ----------------
    assign tx_push  = tx_wr_i && (txcnt != 3'd4);
    assign tx_start = (tx_state == TX_IDLE) && (txcnt != 3'd0) && !cts_i;
    assign tx_pop   = tx_start;

    assign rx_stop_sample = (rx_state == RX_BUSY) && (rxtick == 6'd31) && (rxbit == 4'd9);
    assign rx_push  = rx_stop_sample && (rxcnt != 3'd4);
    assign rx_pop   = rx_rd_i && (rxcnt != 3'd0);

    always_comb begin
        tx_full_o  = (txcnt == 3'd4);
        rts_o      = (rxcnt == 3'd4);
        rx_empty_o = (rxcnt == 3'd0);
        rx_data_o  = rxm[rxrp];
    end

    // ---------------- transmitter ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            txwp     <= 2'd0;
            txrp     <= 2'd0;
            txcnt    <= 3'd0;
            txtick   <= 6'd0;
            txbit    <= 4'd0;
            txsh     <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                txm[txwp] <= tx_data_i;
                txwp      <= txwp + 2'd1;
            end
            txcnt <= txcnt + {2'b00, tx_push} - {2'b00, tx_pop};

            case (tx_state)
                TX_IDLE: begin
                    if (tx_start) begin
                        tx_state <= TX_BUSY;
                        txtick   <= 6'd0;
                        txbit    <= 4'd0;
                        txsh     <= txm[txrp];
                        txrp     <= txrp + 2'd1;
                        txd_o    <= 1'b0;   // start bit
                    end
                end
                TX_BUSY: begin
                    if (txtick == 6'd63) begin
                        txtick <= 6'd0;
                        txbit  <= txbit + 4'd1;
                        if (txbit <= 4'd7) begin
                            // moving to data bit 1..8
                            txd_o <= txsh[0];
                            txsh  <= {1'b0, txsh[7:1]};
                        end else if (txbit == 4'd8) begin
                            // moving to stop bit
                            txd_o <= 1'b1;
                        end else begin
                            // stop bit finished
                            tx_state <= TX_IDLE;
                        end
                    end else begin
                        txtick <= txtick + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ---------------- receiver ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1   <= 1'b1;
            rxd_s2   <= 1'b1;
            rx_state <= RX_IDLE;
            rxtick   <= 6'd0;
            rxbit    <= 4'd0;
            rxsh     <= 8'd0;
            rxwp     <= 2'd0;
            rxrp     <= 2'd0;
            rxcnt    <= 3'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (rx_push) begin
                rxm[rxwp] <= rxsh;
                rxwp      <= rxwp + 2'd1;
            end
            if (rx_pop) begin
                rxrp <= rxrp + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_push} - {2'b00, rx_pop};

            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_s2) begin
                        rx_state <= RX_BUSY;
                        rxtick   <= 6'd0;
                        rxbit    <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    if (rxtick == 6'd31) begin
                        if (rxbit == 4'd0) begin
                            // start bit sample: abort on glitch
                            if (rxd_s2) rx_state <= RX_IDLE;
                        end else if (rxbit <= 4'd8) begin
                            rxsh <= {rxd_s2, rxsh[7:1]};
                        end else begin
                            // stop bit sample: byte is pushed via rx_push
                            rx_state <= RX_IDLE;
                        end
                    end
                    if (rxtick == 6'd63) begin
                        rxtick <= 6'd0;
                        rxbit  <= rxbit + 4'd1;
                    end else begin
                        rxtick <= rxtick + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
