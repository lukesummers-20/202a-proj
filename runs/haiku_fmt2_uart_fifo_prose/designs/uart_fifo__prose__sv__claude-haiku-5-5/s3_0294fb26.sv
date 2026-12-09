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

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwr, txrd;
    logic [2:0] txcnt;
    tx_state_t  tx_state;
    logic [9:0] frame;
    logic [5:0] ttimer;
    logic [3:0] tbit;

    logic tx_push, tx_start;

    assign tx_full_o = (txcnt == 3'd4);
    assign tx_push   = tx_wr_i && (txcnt != 3'd4);
    assign tx_start  = (tx_state == TX_IDLE) && (txcnt != 3'd0) && !cts_i;

    always_comb begin
        if (tx_state == TX_BUSY)
            txd_o = frame[0];
        else
            txd_o = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txwr     <= '0;
            txrd     <= '0;
            txcnt    <= '0;
            tx_state <= TX_IDLE;
            frame    <= 10'h3FF;
            ttimer   <= '0;
            tbit     <= '0;
        end else begin
            if (tx_push) begin
                txmem[txwr] <= tx_data_i;
                txwr        <= txwr + 2'd1;
            end

            if (tx_start) begin
                tx_state <= TX_BUSY;
                frame    <= {1'b1, txmem[txrd], 1'b0};
                txrd     <= txrd + 2'd1;
                tbit     <= '0;
                ttimer   <= '0;
            end else if (tx_state == TX_BUSY) begin
                ttimer <= ttimer + 6'd1;
                if (ttimer == 6'd63) begin
                    frame <= {1'b1, frame[9:1]};
                    tbit  <= tbit + 4'd1;
                    if (tbit == 4'd9)
                        tx_state <= TX_IDLE;
                end
            end

            txcnt <= txcnt + {2'b00, tx_push} - {2'b00, tx_start};
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwr, rxrd;
    logic [2:0] rxcnt;
    rx_state_t  rx_state;
    logic [5:0] rtimer;
    logic [3:0] rbit;
    logic [7:0] rshift;

    logic rx_pop, rx_push, rx_push_ok;

    assign rx_pop     = rx_rd_i && (rxcnt != 3'd0);
    assign rx_push_ok = rx_push && (rxcnt != 3'd4);

    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrd];

    always_comb begin
        rx_push = 1'b0;
        if (rx_state == RX_BUSY && rtimer == 6'd31 && rbit == 4'd9)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rtimer   <= '0;
            rbit     <= '0;
            rshift   <= '0;
            rxwr     <= '0;
            rxrd     <= '0;
            rxcnt    <= '0;
        end else begin
            if (rx_push_ok) begin
                rxmem[rxwr] <= rshift;
                rxwr        <= rxwr + 2'd1;
            end
            if (rx_pop)
                rxrd <= rxrd + 2'd1;

            rxcnt <= rxcnt + {2'b00, rx_push_ok} - {2'b00, rx_pop};

            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= RX_BUSY;
                        rtimer   <= '0;
                        rbit     <= '0;
                    end
                end
                RX_BUSY: begin
                    rtimer <= rtimer + 6'd1;
                    if (rtimer == 6'd31) begin
                        if (rbit == 4'd0) begin
                            if (rxd_i)
                                rx_state <= RX_IDLE;   // false start
                        end else if (rbit <= 4'd8) begin
                            rshift <= {rxd_i, rshift[7:1]};
                        end else begin
                            rx_state <= RX_IDLE;       // stop bit sampled
                        end
                    end
                    if (rtimer == 6'd63)
                        rbit <= rbit + 4'd1;
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
