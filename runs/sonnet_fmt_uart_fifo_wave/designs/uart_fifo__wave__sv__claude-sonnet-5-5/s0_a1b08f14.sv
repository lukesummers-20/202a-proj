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

    // ---------------- TX ----------------
    logic [7:0] tmem [0:3];
    logic [1:0] twp, trp;
    logic [2:0] tcount;
    logic       tbusy;
    logic [5:0] tcnt;
    logic [3:0] tbit;
    logic [8:0] tshift;

    logic t_push, t_pop;

    assign tx_full_o = (tcount == 3'd4);
    assign t_push    = tx_wr_i && (tcount < 3'd4);
    assign t_pop     = !tbusy && !cts_i && (tcount != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            txd_o  <= 1'b1;
            tbusy  <= 1'b0;
            twp    <= 2'd0;
            trp    <= 2'd0;
            tcount <= 3'd0;
            tcnt   <= 6'd0;
            tbit   <= 4'd0;
            tshift <= 9'h1FF;
        end else begin
            if (t_push) begin
                tmem[twp] <= tx_data_i;
                twp       <= twp + 2'd1;
            end
            if (t_pop) begin
                trp <= trp + 2'd1;
            end
            tcount <= tcount + {2'b00, t_push} - {2'b00, t_pop};

            if (!tbusy) begin
                if (t_pop) begin
                    tbusy  <= 1'b1;
                    tcnt   <= 6'd0;
                    tbit   <= 4'd0;
                    tshift <= {1'b1, tmem[trp]};
                    txd_o  <= 1'b0;
                end
            end else begin
                tcnt <= tcnt + 6'd1;
                if (tcnt == 6'd63) begin
                    tcnt <= 6'd0;
                    if (tbit == 4'd9) begin
                        tbusy <= 1'b0;
                        txd_o <= 1'b1;
                    end else begin
                        tbit   <= tbit + 4'd1;
                        txd_o  <= tshift[0];
                        tshift <= {1'b0, tshift[8:1]};
                    end
                end
            end
        end
    end

    // ---------------- RX ----------------
    typedef enum logic {R_IDLE, R_RUN} rstate_t;
    rstate_t    rstate;

    logic [7:0] rmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcount;
    logic       s1, s2;
    logic [5:0] rcnt;
    logic [3:0] rbit;
    logic [7:0] rshift;
    logic       pend;
    logic [5:0] pcnt;
    logic [7:0] pdata;

    logic r_push, r_pop;

    assign r_pop      = rx_rd_i && (rcount != 3'd0);
    assign r_push     = pend && (pcnt == 6'd47) && (rcount < 3'd4);
    assign rx_empty_o = (rcount == 3'd0);
    assign rx_data_o  = rmem[rrp];
    assign rts_o      = (rcount == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            s1     <= 1'b1;
            s2     <= 1'b1;
            rstate <= R_IDLE;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcount <= 3'd0;
            rcnt   <= 6'd0;
            rbit   <= 4'd0;
            rshift <= 8'd0;
            pend   <= 1'b0;
            pcnt   <= 6'd0;
            pdata  <= 8'd0;
        end else begin
            s1 <= rxd_i;
            s2 <= s1;

            // FIFO update
            if (r_push) begin
                rmem[rwp] <= pdata;
                rwp       <= rwp + 2'd1;
            end
            if (r_pop) begin
                rrp <= rrp + 2'd1;
            end
            rcount <= rcount + {2'b00, r_push} - {2'b00, r_pop};

            // delayed store
            if (pend) begin
                pcnt <= pcnt + 6'd1;
                if (pcnt == 6'd47) pend <= 1'b0;
            end

            // receiver FSM
            case (rstate)
                R_IDLE: begin
                    if (!s2) begin
                        rstate <= R_RUN;
                        rcnt   <= 6'd0;
                        rbit   <= 4'd0;
                    end
                end
                R_RUN: begin
                    rcnt <= rcnt + 6'd1;
                    if (rbit == 4'd0) begin
                        if (rcnt == 6'd31) begin
                            rcnt <= 6'd0;
                            if (s2) rstate <= R_IDLE;
                            else    rbit   <= 4'd1;
                        end
                    end else if (rcnt == 6'd63) begin
                        rcnt <= 6'd0;
                        if (rbit == 4'd9) begin
                            rstate <= R_IDLE;
                            if (s2) begin
                                pend  <= 1'b1;
                                pcnt  <= 6'd0;
                                pdata <= rshift;
                            end
                        end else begin
                            rshift <= {s2, rshift[7:1]};
                            rbit   <= rbit + 4'd1;
                        end
                    end
                end
                default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule
