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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;

    // ------------------------------------------------------------------
    // Transmitter state
    // ------------------------------------------------------------------
    logic       tx_busy;
    logic [3:0] tx_bitn;     // 0 = start, 1..8 = data, 9 = stop
    logic [5:0] tx_cnt;      // clk cycles within the bit
    logic [7:0] tx_shreg;

    logic       tx_start;
    logic       tx_push;
    logic       tx_pop;

    assign tx_full_o = (tx_count == 3'd4);
    assign tx_push   = tx_wr_i;
    assign tx_start  = !tx_busy && !cts_i && (tx_count != 3'd0);
    assign tx_pop    = tx_start;

    always_comb begin
        if (!tx_busy)
            txd_o = 1'b1;
        else if (tx_bitn == 4'd0)
            txd_o = 1'b0;
        else if (tx_bitn == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tx_shreg[tx_bitn - 4'd1];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp     <= 2'd0;
            tx_rp     <= 2'd0;
            tx_count  <= 3'd0;
            tx_busy   <= 1'b0;
            tx_bitn   <= 4'd0;
            tx_cnt    <= 6'd0;
            tx_shreg  <= 8'd0;
        end else begin
            // FIFO write
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            // FIFO count
            tx_count <= tx_count + {2'b00, tx_push} - {2'b00, tx_pop};

            // Frame engine
            if (!tx_busy) begin
                if (tx_start) begin
                    tx_busy  <= 1'b1;
                    tx_bitn  <= 4'd0;
                    tx_cnt   <= 6'd0;
                    tx_shreg <= tx_mem[tx_rp];
                    tx_rp    <= tx_rp + 2'd1;
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_bitn == 4'd9) begin
                        tx_busy <= 1'b0;
                        tx_bitn <= 4'd0;
                    end else begin
                        tx_bitn <= tx_bitn + 4'd1;
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxd_ff1, rxd_s;   // synchronizer
    logic       rx_busy;
    logic [3:0] rx_bitn;          // 0 = start, 1..8 = data, 9 = stop
    logic [5:0] rx_cnt;
    logic [7:0] rx_shreg;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    logic       rx_push;
    logic       rx_pop;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rts_o      = (rx_count == 3'd4);
    assign rx_pop     = rx_rd_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_ff1  <= 1'b1;
            rxd_s    <= 1'b1;
            rx_busy  <= 1'b0;
            rx_bitn  <= 4'd0;
            rx_cnt   <= 6'd0;
            rx_shreg <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
            rx_push  <= 1'b0;
        end else begin
            rxd_ff1 <= rxd_i;
            rxd_s   <= rxd_ff1;

            rx_push = 1'b0;

            if (!rx_busy) begin
                if (!rxd_s) begin
                    rx_busy <= 1'b1;
                    rx_bitn <= 4'd0;
                    rx_cnt  <= 6'd0;
                end
            end else begin
                if (rx_cnt == 6'd31) begin
                    if (rx_bitn == 4'd0) begin
                        if (rxd_s)               // false start
                            rx_busy <= 1'b0;
                    end else if (rx_bitn <= 4'd8) begin
                        rx_shreg <= {rxd_s, rx_shreg[7:1]};
                    end else begin               // stop bit sample
                        rx_busy <= 1'b0;
                        if (rx_count < 3'd4)
                            rx_push = 1'b1;
                    end
                end
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= 6'd0;
                    rx_bitn <= rx_bitn + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end
            end

            // FIFO write / read pointers and count
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_shreg;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, rx_pop};
        end
    end

endmodule
