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
    // Transmit FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_fcnt;

    logic       tx_busy;
    logic [5:0] tx_tmr;     // clk cycles within current bit
    logic [3:0] tx_bit;     // number of bit shifts done in frame
    logic [9:0] tx_frame;   // {stop, data[7:0], start}; txd = tx_frame[0]

    logic tx_start, tx_push, tx_pop;

    assign tx_start = !tx_busy && !cts_i && (tx_fcnt != 3'd0);
    assign tx_push  = tx_wr_i && (tx_fcnt != 3'd4);
    assign tx_pop   = tx_start;
    assign tx_full_o = (tx_fcnt == 3'd4);
    assign txd_o     = tx_frame[0];

    // ------------------------------------------------------------------
    // Receive FIFO (4 entries)
    // ------------------------------------------------------------------
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_fcnt;

    logic       rx_sync1, rx_sync2;
    logic       rx_busy;
    logic [5:0] rx_tmr;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_push, rx_pop;

    assign rx_pop    = rx_rd_i && (rx_fcnt != 3'd0);
    assign rx_push   = rx_busy && (rx_tmr == 6'd31) && (rx_bit == 4'd9) && (rx_fcnt != 3'd4);
    assign rx_data_o = rx_mem[rx_rp];
    assign rx_empty_o = (rx_fcnt == 3'd0);
    assign rts_o      = (rx_fcnt == 3'd4);

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_fcnt  <= 3'd0;
            tx_busy  <= 1'b0;
            tx_tmr   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_frame <= 10'h3FF;

            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_fcnt  <= 3'd0;
            rx_sync1 <= 1'b1;
            rx_sync2 <= 1'b1;
            rx_busy  <= 1'b0;
            rx_tmr   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            // ---------------- transmit FIFO ----------------
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) begin
                tx_rp <= tx_rp + 2'd1;
            end
            tx_fcnt <= tx_fcnt + {2'd0, tx_push} - {2'd0, tx_pop};

            // ---------------- transmitter ----------------
            if (!tx_busy) begin
                if (tx_start) begin
                    tx_busy  <= 1'b1;
                    tx_tmr   <= 6'd0;
                    tx_bit   <= 4'd0;
                    tx_frame <= {1'b1, tx_mem[tx_rp], 1'b0};
                end
            end else begin
                tx_tmr <= tx_tmr + 6'd1;
                if (tx_tmr == 6'd63) begin
                    tx_frame <= {1'b1, tx_frame[9:1]};
                    tx_bit   <= tx_bit + 4'd1;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end
                end
            end

            // ---------------- receive FIFO ----------------
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_fcnt <= rx_fcnt + {2'd0, rx_push} - {2'd0, rx_pop};

            // ---------------- receiver ----------------
            rx_sync1 <= rxd_i;
            rx_sync2 <= rx_sync1;

            if (!rx_busy) begin
                if (!rx_sync2) begin
                    rx_busy <= 1'b1;
                    rx_tmr  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                rx_tmr <= rx_tmr + 6'd1;
                if (rx_tmr == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit must still be low at mid-bit
                        if (rx_sync2) rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh[rx_bit - 4'd1] <= rx_sync2;
                    end else if (rx_bit == 4'd9) begin
                        rx_busy <= 1'b0;
                    end
                end
                if (rx_tmr == 6'd63) begin
                    rx_bit <= rx_bit + 4'd1;
                end
            end
        end
    end

endmodule
