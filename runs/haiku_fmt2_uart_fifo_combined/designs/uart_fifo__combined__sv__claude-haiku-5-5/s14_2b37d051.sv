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

    state_t      tx_state;
    state_t      rx_state;

    // ---------------- Transmit side ----------------
    logic [7:0]  txmem [0:3];
    logic [1:0]  twp;
    logic [1:0]  trp;
    logic [2:0]  tcount;
    logic        tpush;
    logic        tpop;
    logic [3:0]  tbit;
    logic [5:0]  tcnt;
    logic [7:0]  tsh;

    assign tx_full_o = (tcount == 3'd4);
    assign tpush     = tx_wr_i;
    assign tpop      = (tx_state == IDLE) && !cts_i && (tcount != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            twp      <= 2'd0;
            trp      <= 2'd0;
            tcount   <= 3'd0;
            tx_state <= IDLE;
            txd_o    <= 1'b1;
            tbit     <= 4'd0;
            tcnt     <= 6'd0;
            tsh      <= 8'd0;
        end else begin
            if (tpush) begin
                txmem[twp] <= tx_data_i;
                twp        <= twp + 2'd1;
            end
            if (tpop) begin
                trp <= trp + 2'd1;
            end
            tcount <= tcount + {2'b0, tpush} - {2'b0, tpop};

            case (tx_state)
                IDLE: begin
                    if (tpop) begin
                        tx_state <= ACTIVE;
                        tbit     <= 4'd0;
                        tcnt     <= 6'd0;
                        tsh      <= txmem[trp];
                        txd_o    <= 1'b0;
                    end
                end
                ACTIVE: begin
                    if (tcnt == 6'd63) begin
                        tcnt <= 6'd0;
                        if (tbit == 4'd9) begin
                            tx_state <= IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tbit  <= tbit + 4'd1;
                            txd_o <= (tbit == 4'd8) ? 1'b1 : tsh[tbit[2:0]];
                        end
                    end else begin
                        tcnt <= tcnt + 6'd1;
                    end
                end
                default: tx_state <= IDLE;
            endcase
        end
    end

    // ---------------- Receive input synchroniser ----------------
    logic r1;
    logic r2;

    always_ff @(posedge clk) begin
        r1 <= rxd_i;
        r2 <= r1;
    end

    // ---------------- Receive side ----------------
    logic [7:0]  rmem [0:3];
    logic [1:0]  rwp;
    logic [1:0]  rrp;
    logic [2:0]  rcount;
    logic        rpush;
    logic        rpop;
    logic [3:0]  rbit;
    logic [5:0]  rcnt;
    logic [7:0]  rsh;

    assign rx_empty_o = (rcount == 3'd0);
    assign rts_o      = (rcount == 3'd4);
    assign rx_data_o  = rmem[rrp];
    assign rpop       = rx_rd_i;
    assign rpush      = (rx_state == ACTIVE) && (rcnt == 6'd31) && (rbit == 4'd9) && (rcount != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rwp      <= 2'd0;
            rrp      <= 2'd0;
            rcount   <= 3'd0;
            rx_state <= IDLE;
            rbit     <= 4'd0;
            rcnt     <= 6'd0;
            rsh      <= 8'd0;
        end else begin
            if (rpush) begin
                rmem[rwp] <= rsh;
                rwp       <= rwp + 2'd1;
            end
            if (rpop) begin
                rrp <= rrp + 2'd1;
            end
            rcount <= rcount + {2'b0, rpush} - {2'b0, rpop};

            case (rx_state)
                IDLE: begin
                    if (!r2) begin
                        rx_state <= ACTIVE;
                        rcnt     <= 6'd0;
                        rbit     <= 4'd0;
                    end
                end
                ACTIVE: begin
                    rcnt <= rcnt + 6'd1;
                    if (rcnt == 6'd31) begin
                        if (rbit == 4'd9) begin
                            rx_state <= IDLE;
                        end else if (rbit != 4'd0) begin
                            rsh <= {r2, rsh[7:1]};
                        end
                    end
                    if (rcnt == 6'd63) begin
                        rbit <= rbit + 4'd1;
                    end
                end
                default: rx_state <= IDLE;
            endcase
        end
    end

endmodule
