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

    typedef enum logic [0:0] {IDLE = 1'b0, ACTIVE = 1'b1} state_t;

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] txwr, txrd;
    logic [2:0] txcnt;

    // ---------------- Transmit engine ----------------
    state_t     tx_st;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [9:0] tx_sh;

    // ---------------- Receive synchronizer / FIFO / engine ----------------
    logic [1:0] rx_sync;
    logic [7:0] rxmem [0:3];
    logic [1:0] rxwr, rxrd;
    logic [2:0] rxcnt;

    state_t     rx_st;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic       tx_start;
    logic       tx_pop;
    logic       rx_push;
    logic       rx_pop;
    logic       rxd_s;

    assign rxd_s     = rx_sync[1];
    assign tx_start  = (tx_st == IDLE) && !cts_i && (txcnt != 3'd0);
    assign tx_pop    = tx_start;
    assign rx_push   = (rx_st == ACTIVE) && (rx_cyc == 6'd31) && (rx_bit == 4'd9) && (rxcnt != 3'd4);
    assign rx_pop    = rx_rd_i && (rxcnt != 3'd0);

    assign tx_full_o = (txcnt == 3'd4);
    assign rts_o     = (rxcnt == 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rx_data_o = rxmem[rxrd];

    // Serial output: start bit, data LSB first, stop bit; idle is 1
    assign txd_o = (tx_st == ACTIVE) ? tx_sh[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            txwr      <= 2'd0;
            txrd      <= 2'd0;
            txcnt     <= 3'd0;
            tx_st     <= IDLE;
            tx_cyc    <= 6'd0;
            tx_bit    <= 4'd0;
            tx_sh     <= 10'h3FF;
            rx_sync   <= 2'b11;
            rxwr      <= 2'd0;
            rxrd      <= 2'd0;
            rxcnt     <= 3'd0;
            rx_st     <= IDLE;
            rx_cyc    <= 6'd0;
            rx_bit    <= 4'd0;
            rx_sh     <= 8'd0;
        end else begin
            // Synchronize asynchronous serial input
            rx_sync <= {rx_sync[0], rxd_i};

            // ---- Transmit FIFO ----
            if (tx_wr_i) begin
                txmem[txwr] <= tx_data_i;
                txwr        <= txwr + 2'd1;
            end
            if (tx_pop) begin
                txrd <= txrd + 2'd1;
            end
            case ({tx_wr_i, tx_pop})
                2'b10:   txcnt <= txcnt + 3'd1;
                2'b01:   txcnt <= txcnt - 3'd1;
                default: txcnt <= txcnt;
            endcase

            // ---- Transmit engine ----
            case (tx_st)
                IDLE: begin
                    if (tx_start) begin
                        tx_st  <= ACTIVE;
                        tx_sh  <= {1'b1, txmem[txrd], 1'b0};
                        tx_cyc <= 6'd0;
                        tx_bit <= 4'd0;
                    end
                end
                ACTIVE: begin
                    if (tx_cyc == 6'd63) begin
                        tx_cyc <= 6'd0;
                        tx_sh  <= {1'b1, tx_sh[9:1]};
                        if (tx_bit == 4'd9) begin
                            tx_st <= IDLE;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                        end
                    end else begin
                        tx_cyc <= tx_cyc + 6'd1;
                    end
                end
                default: tx_st <= IDLE;
            endcase

            // ---- Receive engine ----
            case (rx_st)
                IDLE: begin
                    if (!rxd_s) begin
                        rx_st  <= ACTIVE;
                        rx_cyc <= 6'd0;
                        rx_bit <= 4'd0;
                    end
                end
                ACTIVE: begin
                    if (rx_cyc == 6'd31) begin
                        if (rx_bit >= 4'd1 && rx_bit <= 4'd8) begin
                            rx_sh <= {rxd_s, rx_sh[7:1]};
                        end
                        if (rx_bit == 4'd9) begin
                            rx_st <= IDLE;
                        end
                    end
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= 6'd0;
                        rx_bit <= rx_bit + 4'd1;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                default: rx_st <= IDLE;
            endcase

            // ---- Receive FIFO ----
            if (rx_push) begin
                rxmem[rxwr] <= rx_sh;
                rxwr        <= rxwr + 2'd1;
            end
            if (rx_pop) begin
                rxrd <= rxrd + 2'd1;
            end
            case ({rx_push, rx_pop})
                2'b10:   rxcnt <= rxcnt + 3'd1;
                2'b01:   rxcnt <= rxcnt - 3'd1;
                default: rxcnt <= rxcnt;
            endcase
        end
    end

endmodule
