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

    typedef enum logic {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    typedef enum logic {RX_IDLE = 1'b0, RX_RUN  = 1'b1} rx_state_t;

    // ---------------- TX ----------------
    logic [7:0] tmem [0:3];
    logic [1:0] twr, trd;
    logic [2:0] tcount;
    tx_state_t  tstate;
    logic [5:0] tcnt;
    logic [3:0] tbit;
    logic [9:0] tsh;

    logic tstart;
    assign tstart = (tstate == TX_IDLE) && !cts_i && (tcount != 3'd0);

    assign txd_o     = (tstate == TX_BUSY) ? tsh[0] : 1'b1;
    assign tx_full_o = (tcount == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            twr    <= 2'd0;
            trd    <= 2'd0;
            tcount <= 3'd0;
            tstate <= TX_IDLE;
            tcnt   <= 6'd0;
            tbit   <= 4'd0;
            tsh    <= 10'h3FF;
        end else begin
            if (tx_wr_i) begin
                tmem[twr] <= tx_data_i;
                twr       <= twr + 2'd1;
            end
            if (tx_wr_i && !tstart)      tcount <= tcount + 3'd1;
            else if (!tx_wr_i && tstart) tcount <= tcount - 3'd1;

            if (tstart) begin
                tstate <= TX_BUSY;
                tsh    <= {1'b1, tmem[trd], 1'b0};
                trd    <= trd + 2'd1;
                tcnt   <= 6'd0;
                tbit   <= 4'd0;
            end else if (tstate == TX_BUSY) begin
                tcnt <= tcnt + 6'd1;
                if (tcnt == 6'd63) begin
                    tcnt <= 6'd0;
                    tsh  <= {1'b1, tsh[9:1]};
                    if (tbit == 4'd9) tstate <= TX_IDLE;
                    else              tbit   <= tbit + 4'd1;
                end
            end
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rmem [0:3];
    logic [1:0] rwr, rrd;
    logic [2:0] rcount;
    logic       rx_m, rx_s;
    rx_state_t  rstate;
    logic [5:0] rcnt;
    logic [3:0] rbit;
    logic [7:0] rsh;
    logic       pend;
    logic [5:0] pcnt;
    logic [7:0] pdata;

    logic push, pop;
    assign push = pend && (pcnt == 6'd0) && (rcount < 3'd4);
    assign pop  = rx_rd_i && (rcount != 3'd0);

    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = (rcount == 3'd4);
    assign rx_data_o  = rmem[rrd];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_m   <= 1'b1;
            rx_s   <= 1'b1;
            rwr    <= 2'd0;
            rrd    <= 2'd0;
            rcount <= 3'd0;
            rstate <= RX_IDLE;
            rcnt   <= 6'd0;
            rbit   <= 4'd0;
            rsh    <= 8'd0;
            pend   <= 1'b0;
            pcnt   <= 6'd0;
            pdata  <= 8'd0;
        end else begin
            rx_m <= rxd_i;
            rx_s <= rx_m;

            // receiver
            case (rstate)
                RX_IDLE: begin
                    if (!rx_s) begin
                        rstate <= RX_RUN;
                        rcnt   <= 6'd0;
                        rbit   <= 4'd0;
                    end
                end
                default: begin
                    rcnt <= rcnt + 6'd1;
                    if (rcnt == ((rbit == 4'd0) ? 6'd31 : 6'd63)) begin
                        rcnt <= 6'd0;
                        if (rbit == 4'd0) begin
                            if (rx_s) rstate <= RX_IDLE;
                            else      rbit   <= 4'd1;
                        end else if (rbit <= 4'd8) begin
                            rsh  <= {rx_s, rsh[7:1]};
                            rbit <= rbit + 4'd1;
                        end else begin
                            rstate <= RX_IDLE;
                            pend   <= 1'b1;
                            pcnt   <= 6'd52;
                            pdata  <= rsh;
                        end
                    end
                end
            endcase

            // delayed push into receive FIFO
            if (pend) begin
                if (pcnt == 6'd0) pend <= 1'b0;
                else              pcnt <= pcnt - 6'd1;
            end
            if (push) begin
                rmem[rwr] <= pdata;
                rwr       <= rwr + 2'd1;
            end
            if (pop) rrd <= rrd + 2'd1;

            if (push && !pop)      rcount <= rcount + 3'd1;
            else if (!push && pop) rcount <= rcount - 3'd1;
        end
    end

endmodule
