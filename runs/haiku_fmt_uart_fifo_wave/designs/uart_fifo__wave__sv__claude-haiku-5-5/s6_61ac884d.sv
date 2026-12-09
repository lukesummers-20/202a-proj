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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    tx_state_t tx_state;
    rx_state_t rx_state;

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [4];
    logic [1:0] twr, trd;
    logic [2:0] tcnt;
    logic       tpop, tpush;

    // ---------------- Transmit engine ----------------
    logic [5:0] tclk;
    logic [3:0] tidx;
    logic [7:0] tsh;

    assign tx_full_o = (tcnt == 3'd4);
    assign tpop  = (tx_state == T_IDLE) && (tcnt != 3'd0) && !cts_i;
    assign tpush = tx_wr_i && (tcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            twr   <= 2'd0;
            trd   <= 2'd0;
            tcnt  <= 3'd0;
            tx_state <= T_IDLE;
            txd_o <= 1'b1;
            tclk  <= 6'd0;
            tidx  <= 4'd0;
            tsh   <= 8'd0;
        end else begin
            if (tpush) begin
                txmem[twr] <= tx_data_i;
                twr <= twr + 2'd1;
            end
            if (tpop) begin
                trd <= trd + 2'd1;
            end
            tcnt <= tcnt + {2'b00, tpush} - {2'b00, tpop};

            case (tx_state)
                T_IDLE: begin
                    txd_o <= 1'b1;
                    if (tpop) begin
                        tx_state <= T_BUSY;
                        txd_o    <= 1'b0;   // start bit
                        tsh      <= txmem[trd];
                        tidx     <= 4'd0;
                        tclk     <= 6'd0;
                    end
                end
                T_BUSY: begin
                    if (tclk == 6'd63) begin
                        tclk <= 6'd0;
                        if (tidx == 4'd9) begin
                            tx_state <= T_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tidx <= tidx + 4'd1;
                            if (tidx < 4'd8)
                                txd_o <= tsh[tidx];
                            else
                                txd_o <= 1'b1;   // stop bit
                        end
                    end else begin
                        tclk <= tclk + 6'd1;
                    end
                end
                default: tx_state <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receive FIFO ----------------
    logic [7:0] rxmem [4];
    logic [1:0] rwr, rrd;
    logic [2:0] rcnt;
    logic       rpop, rpush;

    assign rx_empty_o = (rcnt == 3'd0);
    assign rts_o      = (rcnt == 3'd4);
    assign rx_data_o  = rxmem[rrd];
    assign rpop       = rx_rd_i && (rcnt != 3'd0);

    // ---------------- Receive engine ----------------
    logic [5:0] rphase;
    logic [3:0] ridx;
    logic [7:0] rsh;

    assign rpush = (rx_state == R_BUSY) && (rphase == 6'd32) && (ridx == 4'd9) && (rcnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rwr      <= 2'd0;
            rrd      <= 2'd0;
            rcnt     <= 3'd0;
            rx_state <= R_IDLE;
            rphase   <= 6'd0;
            ridx     <= 4'd0;
            rsh      <= 8'd0;
        end else begin
            if (rpush) begin
                rxmem[rwr] <= rsh;
                rwr <= rwr + 2'd1;
            end
            if (rpop) begin
                rrd <= rrd + 2'd1;
            end
            rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

            case (rx_state)
                R_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= R_BUSY;
                        rphase   <= 6'd0;
                        ridx     <= 4'd0;
                    end
                end
                R_BUSY: begin
                    if (rphase == 6'd32) begin
                        if (ridx >= 4'd1 && ridx <= 4'd8)
                            rsh <= {rxd_i, rsh[7:1]};
                        if (ridx == 4'd9)
                            rx_state <= R_IDLE;
                    end
                    if (rphase == 6'd63) begin
                        rphase <= 6'd0;
                        ridx   <= ridx + 4'd1;
                    end else begin
                        rphase <= rphase + 6'd1;
                    end
                end
                default: rx_state <= R_IDLE;
            endcase
        end
    end

endmodule
