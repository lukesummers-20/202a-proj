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
    // Types
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    // ------------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------------
    tx_state_t       tx_state;
    logic [7:0]      tmem [0:3];
    logic [1:0]      twr;
    logic [1:0]      trd;
    logic [2:0]      tcnt;
    logic [5:0]      tc;      // clk cycle counter within bit
    logic [3:0]      tidx;    // bit index: 0 start, 1..8 data, 9 stop
    logic [7:0]      tsh;     // byte being transmitted
    logic            tstart;

    always_comb begin
        tstart = (tx_state == TX_IDLE) && (tcnt != 3'd0) && !cts_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            twr      <= 2'd0;
            trd      <= 2'd0;
            tcnt     <= 3'd0;
            tx_state <= TX_IDLE;
            tc       <= 6'd0;
            tidx     <= 4'd0;
            tsh      <= 8'd0;
        end else begin
            if (tx_wr_i) begin
                tmem[twr] <= tx_data_i;
                twr       <= twr + 2'd1;
            end

            if (tstart) begin
                trd      <= trd + 2'd1;
                tsh      <= tmem[trd];
                tx_state <= TX_BUSY;
                tc       <= 6'd0;
                tidx     <= 4'd0;
            end else if (tx_state == TX_BUSY) begin
                tc <= tc + 6'd1;
                if (tc == 6'd63) begin
                    tidx <= tidx + 4'd1;
                    if (tidx == 4'd9) begin
                        tx_state <= TX_IDLE;
                    end
                end
            end

            tcnt <= tcnt + {2'b00, tx_wr_i} - {2'b00, tstart};
        end
    end

    always_comb begin
        if (tx_state == TX_IDLE)
            txd_o = 1'b1;
        else if (tidx == 4'd0)
            txd_o = 1'b0;
        else if (tidx == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tsh[tidx - 4'd1];
    end

    always_comb begin
        tx_full_o = (tcnt == 3'd4);
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic        rxd_m;   // synchronizer stage 1
    logic        rxd_s;   // synchronizer stage 2
    rx_state_t   rx_state;
    logic [5:0]  rc;      // clk cycle counter within bit
    logic [3:0]  ridx;    // 0 start, 1..8 data, 9 stop
    logic [7:0]  rsh;     // shift register for received bits
    logic [7:0]  rmem [0:3];
    logic [1:0]  rwr;
    logic [1:0]  rrd;
    logic [2:0]  rcnt;
    logic        rpush;

    always_comb begin
        rpush = (rx_state == RX_BUSY) && (rc == 6'd31) && (ridx == 4'd9) && (rcnt != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_m    <= 1'b1;
            rxd_s    <= 1'b1;
            rx_state <= RX_IDLE;
            rc       <= 6'd0;
            ridx     <= 4'd0;
            rsh      <= 8'd0;
            rwr      <= 2'd0;
            rrd      <= 2'd0;
            rcnt     <= 3'd0;
        end else begin
            rxd_m <= rxd_i;
            rxd_s <= rxd_m;

            if (rx_state == RX_IDLE) begin
                if (!rxd_s) begin
                    rx_state <= RX_BUSY;
                    rc       <= 6'd0;
                    ridx     <= 4'd0;
                end
            end else begin
                rc <= rc + 6'd1;
                if (rc == 6'd31) begin
                    ridx <= ridx + 4'd1;
                    if (ridx >= 4'd1 && ridx <= 4'd8) begin
                        rsh <= {rxd_s, rsh[7:1]};
                    end
                    if (ridx == 4'd9) begin
                        rx_state <= RX_IDLE;
                    end
                end
            end

            if (rpush) begin
                rmem[rwr] <= rsh;
                rwr       <= rwr + 2'd1;
            end

            if (rx_rd_i) begin
                rrd <= rrd + 2'd1;
            end

            rcnt <= rcnt + {2'b00, rpush} - {2'b00, rx_rd_i};
        end
    end

    always_comb begin
        rx_data_o  = rmem[rrd];
        rx_empty_o = (rcnt == 3'd0);
        rts_o      = (rcnt == 3'd4);
    end

endmodule
