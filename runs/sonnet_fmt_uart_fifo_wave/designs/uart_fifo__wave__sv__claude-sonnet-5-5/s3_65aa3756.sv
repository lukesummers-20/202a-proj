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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tstate_t;
    typedef enum logic [1:0] {R_IDLE = 2'd0, R_START = 2'd1, R_DATA = 2'd2, R_STOP = 2'd3} rstate_t;

    // ---------------- TX FIFO ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] txw, txr;
    logic [2:0] txcnt;

    tstate_t    tstate;
    logic [5:0] tbaud;
    logic [3:0] tbit;
    logic [8:0] tsh;

    logic tx_wr_ok, tx_pop;

    always_comb begin
        tx_wr_ok = tx_wr_i && (txcnt != 3'd4);
        tx_pop   = (tstate == T_IDLE) && !cts_i && (txcnt != 3'd0);
    end

    assign tx_full_o = (txcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            txw    <= 2'd0;
            txr    <= 2'd0;
            txcnt  <= 3'd0;
            tstate <= T_IDLE;
            tbaud  <= 6'd0;
            tbit   <= 4'd0;
            tsh    <= 9'h1FF;
            txd_o  <= 1'b1;
        end else begin
            if (tx_wr_ok) begin
                txmem[txw] <= tx_data_i;
                txw <= txw + 2'd1;
            end
            txcnt <= txcnt + {2'b00, tx_wr_ok} - {2'b00, tx_pop};

            case (tstate)
                T_IDLE: begin
                    tbaud <= 6'd0;
                    tbit  <= 4'd0;
                    if (tx_pop) begin
                        tsh    <= {1'b1, txmem[txr]};
                        txr    <= txr + 2'd1;
                        txd_o  <= 1'b0;
                        tstate <= T_BUSY;
                    end
                end
                T_BUSY: begin
                    tbaud <= tbaud + 6'd1;
                    if (tbaud == 6'd63) begin
                        if (tbit == 4'd9) begin
                            tstate <= T_IDLE;
                            txd_o  <= 1'b1;
                        end else begin
                            tbit  <= tbit + 4'd1;
                            txd_o <= tsh[0];
                            tsh   <= {1'b1, tsh[8:1]};
                        end
                    end
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // ---------------- RX ----------------
    logic       sync1, sync2;
    rstate_t    rstate;
    logic [5:0] rcnt;
    logic [2:0] rbit;
    logic [7:0] rsh;
    logic [7:0] rhold;
    logic       pend;
    logic [5:0] pcnt;

    logic [7:0] rxmem [0:3];
    logic [1:0] rxw, rxr;
    logic [2:0] rxcnt;

    logic rx_wr, rx_rd_ok;

    always_comb begin
        rx_wr    = pend && (pcnt == 6'd48) && (rxcnt != 3'd4);
        rx_rd_ok = rx_rd_i && (rxcnt != 3'd0);
    end

    assign rx_data_o  = rxmem[rxr];
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rts_o      = (rxcnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            sync1  <= 1'b1;
            sync2  <= 1'b1;
            rstate <= R_IDLE;
            rcnt   <= 6'd0;
            rbit   <= 3'd0;
            rsh    <= 8'd0;
            rhold  <= 8'd0;
            pend   <= 1'b0;
            pcnt   <= 6'd0;
            rxw    <= 2'd0;
            rxr    <= 2'd0;
            rxcnt  <= 3'd0;
        end else begin
            sync1 <= rxd_i;
            sync2 <= sync1;

            // pending commit of a received byte (delayed to after stop bit end)
            if (pend) begin
                if (pcnt == 6'd48) begin
                    pend <= 1'b0;
                    pcnt <= 6'd0;
                end else begin
                    pcnt <= pcnt + 6'd1;
                end
            end
            if (rx_wr) begin
                rxmem[rxw] <= rhold;
                rxw <= rxw + 2'd1;
            end
            if (rx_rd_ok) rxr <= rxr + 2'd1;
            rxcnt <= rxcnt + {2'b00, rx_wr} - {2'b00, rx_rd_ok};

            case (rstate)
                R_IDLE: begin
                    rcnt <= 6'd0;
                    rbit <= 3'd0;
                    if (!sync2) rstate <= R_START;
                end
                R_START: begin
                    if (rcnt == 6'd31) begin
                        rcnt <= 6'd0;
                        if (!sync2) rstate <= R_DATA;
                        else        rstate <= R_IDLE;
                    end else begin
                        rcnt <= rcnt + 6'd1;
                    end
                end
                R_DATA: begin
                    if (rcnt == 6'd63) begin
                        rcnt <= 6'd0;
                        rsh  <= {sync2, rsh[7:1]};
                        if (rbit == 3'd7) rstate <= R_STOP;
                        rbit <= rbit + 3'd1;
                    end else begin
                        rcnt <= rcnt + 6'd1;
                    end
                end
                R_STOP: begin
                    if (rcnt == 6'd63) begin
                        rcnt   <= 6'd0;
                        rstate <= R_IDLE;
                        if (sync2) begin
                            rhold <= rsh;
                            pend  <= 1'b1;
                            pcnt  <= 6'd0;
                        end
                    end else begin
                        rcnt <= rcnt + 6'd1;
                    end
                end
                default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule
