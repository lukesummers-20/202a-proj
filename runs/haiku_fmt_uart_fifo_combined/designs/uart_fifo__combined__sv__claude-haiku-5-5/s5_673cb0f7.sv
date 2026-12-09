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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_st_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_st_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [4];
    logic [1:0] txwp, txrp;
    logic [2:0] txcnt;
    tx_st_t     txst;
    logic [7:0] txsh;
    logic [5:0] txc;
    logic [3:0] txbit;
    logic       tx_pop;
    logic       tx_push;

    assign tx_push = tx_wr_i;
    assign tx_pop  = (txst == T_IDLE) && !cts_i && (txcnt != 3'd0);
    assign tx_full_o = (txcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            txwp   <= 2'd0;
            txrp   <= 2'd0;
            txcnt  <= 3'd0;
            txst   <= T_IDLE;
            txsh   <= 8'd0;
            txc    <= 6'd0;
            txbit  <= 4'd0;
            txd_o  <= 1'b1;
        end else begin
            if (tx_push) begin
                txmem[txwp] <= tx_data_i;
                txwp <= txwp + 2'd1;
            end
            txcnt <= txcnt + {2'd0, tx_push} - {2'd0, tx_pop};

            if (tx_pop) begin
                txrp  <= txrp + 2'd1;
                txsh  <= txmem[txrp];
                txst  <= T_BUSY;
                txc   <= 6'd0;
                txbit <= 4'd0;
                txd_o <= 1'b0;             // start bit begins
            end else if (txst == T_BUSY) begin
                if (txc == 6'd63) begin
                    txc <= 6'd0;
                    if (txbit == 4'd9) begin
                        txst  <= T_IDLE;
                        txd_o <= 1'b1;     // stop bit completed
                    end else begin
                        txbit <= txbit + 4'd1;
                        if (txbit == 4'd0)
                            txd_o <= txsh[0];
                        else if (txbit <= 4'd7)
                            txd_o <= txsh[txbit[2:0]];
                        else
                            txd_o <= 1'b1;
                    end
                end else begin
                    txc <= txc + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rxwp, rxrp;
    logic [2:0] rxcnt;
    logic       rxs1, rxs;
    rx_st_t     rxst;
    logic [5:0] rxc;
    logic [3:0] rxbit;
    logic [7:0] rxsh;
    logic       rx_push;
    logic       rx_pop;

    assign rx_pop   = rx_rd_i && (rxcnt != 3'd0);
    assign rx_push  = (rxst == R_BUSY) && (rxc == 6'd31) && (rxbit == 4'd9) && (rxcnt != 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_data_o  = rxmem[rxrp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rxwp  <= 2'd0;
            rxrp  <= 2'd0;
            rxcnt <= 3'd0;
            rxs1  <= 1'b1;
            rxs   <= 1'b1;
            rxst  <= R_IDLE;
            rxc   <= 6'd0;
            rxbit <= 4'd0;
            rxsh  <= 8'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;

            if (rx_push) begin
                rxmem[rxwp] <= rxsh;
                rxwp <= rxwp + 2'd1;
            end
            if (rx_pop)
                rxrp <= rxrp + 2'd1;
            rxcnt <= rxcnt + {2'd0, rx_push} - {2'd0, rx_pop};

            case (rxst)
                R_IDLE: begin
                    if (!rxs) begin
                        rxst  <= R_BUSY;
                        rxc   <= 6'd0;
                        rxbit <= 4'd0;
                    end
                end
                R_BUSY: begin
                    if (rxc == 6'd31) begin
                        if (rxbit >= 4'd1 && rxbit <= 4'd8)
                            rxsh <= {rxs, rxsh[7:1]};
                        if (rxbit == 4'd9)
                            rxst <= R_IDLE;   // stop bit sampled; accept next start early
                    end
                    if (rxc == 6'd63) begin
                        rxc   <= 6'd0;
                        rxbit <= rxbit + 4'd1;
                    end else begin
                        rxc <= rxc + 6'd1;
                    end
                end
                default: rxst <= R_IDLE;
            endcase
        end
    end

endmodule
