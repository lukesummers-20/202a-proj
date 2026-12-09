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

    // ------------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;

    tx_state_t       tstate;
    logic [7:0]      tmem [4];
    logic [1:0]      twp, trp;
    logic [2:0]      tcount;
    logic [5:0]      tcnt;
    logic [3:0]      tidx;
    logic [7:0]      tsh;
    logic            tx_pop;

    assign tx_full_o = tcount[2];

    always_comb begin
        tx_pop = (tstate == T_IDLE) && !cts_i && (tcount != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tstate <= T_IDLE;
            txd_o  <= 1'b1;
            twp    <= 2'd0;
            trp    <= 2'd0;
            tcount <= 3'd0;
            tcnt   <= 6'd0;
            tidx   <= 4'd0;
            tsh    <= 8'd0;
        end else begin
            // FIFO write
            if (tx_wr_i) begin
                tmem[twp] <= tx_data_i;
                twp       <= twp + 2'd1;
            end
            // FIFO count
            if (tx_wr_i && !tx_pop)
                tcount <= tcount + 3'd1;
            else if (tx_pop && !tx_wr_i)
                tcount <= tcount - 3'd1;

            if (tx_pop)
                trp <= trp + 2'd1;

            // Transmitter FSM
            case (tstate)
                T_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tstate <= T_BUSY;
                        tsh    <= tmem[trp];
                        txd_o  <= 1'b0;   // start bit
                        tcnt   <= 6'd0;
                        tidx   <= 4'd0;
                    end
                end
                T_BUSY: begin
                    if (tcnt == 6'd63) begin
                        tcnt <= 6'd0;
                        if (tidx == 4'd9) begin
                            tstate <= T_IDLE;
                            txd_o  <= 1'b1;   // stop bit done
                        end else begin
                            tidx <= tidx + 4'd1;
                            if (tidx == 4'd8)
                                txd_o <= 1'b1;        // stop bit
                            else
                                txd_o <= tsh[tidx[2:0]]; // data bit
                        end
                    end else begin
                        tcnt <= tcnt + 6'd1;
                    end
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_RUN = 1'b1} rx_state_t;

    rx_state_t       rstate;
    logic [7:0]      rmem [4];
    logic [1:0]      rwp, rrp;
    logic [2:0]      rcount;
    logic [5:0]      rc;
    logic [3:0]      ridx;
    logic [7:0]      rsh;
    logic            rx_push;

    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = rcount[2];
    assign rx_data_o  = rmem[rrp];

    always_comb begin
        rx_push = (rstate == R_RUN) && (rc == 6'd31) && (ridx == 4'd9) &&
                  rxd_i && (rcount != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rstate <= R_IDLE;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            rcount <= 3'd0;
            rc     <= 6'd0;
            ridx   <= 4'd0;
            rsh    <= 8'd0;
        end else begin
            // FIFO write
            if (rx_push) begin
                rmem[rwp] <= rsh;
                rwp       <= rwp + 2'd1;
            end
            // FIFO read
            if (rx_rd_i)
                rrp <= rrp + 2'd1;
            // FIFO count
            if (rx_push && !rx_rd_i)
                rcount <= rcount + 3'd1;
            else if (rx_rd_i && !rx_push)
                rcount <= rcount - 3'd1;

            // Receiver FSM
            case (rstate)
                R_IDLE: begin
                    if (!rxd_i) begin
                        rstate <= R_RUN;
                        rc     <= 6'd0;
                        ridx   <= 4'd0;
                    end
                end
                R_RUN: begin
                    rc <= rc + 6'd1;
                    if (rc == 6'd31) begin
                        if (ridx == 4'd0) begin
                            // start bit centre
                            if (rxd_i)
                                rstate <= R_IDLE;   // false start
                            else
                                ridx <= 4'd1;
                        end else if (ridx <= 4'd8) begin
                            // data bit centre, LSB first
                            rsh  <= {rxd_i, rsh[7:1]};
                            ridx <= ridx + 4'd1;
                        end else begin
                            // stop bit centre
                            rstate <= R_IDLE;
                        end
                    end
                end
                default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule
