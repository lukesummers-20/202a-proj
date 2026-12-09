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

    typedef enum logic [0:0] {
        TX_IDLE   = 1'b0,
        TX_ACTIVE = 1'b1
    } tx_state_t;

    typedef enum logic [0:0] {
        RX_IDLE   = 1'b0,
        RX_ACTIVE = 1'b1
    } rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    tx_state_t  tx_state;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       tx_start;
    logic       tx_push;

    assign tx_start  = (tx_state == TX_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= TX_IDLE;
            tx_cyc   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            // FIFO write
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end

            // FIFO count update
            if (tx_push && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_push && tx_start)
                tx_cnt <= tx_cnt - 3'd1;

            // Frame transmitter
            if (tx_start) begin
                tx_rp    <= tx_rp + 2'd1;
                tx_state <= TX_ACTIVE;
                tx_cyc   <= 6'd0;
                tx_bit   <= 4'd0;
                tx_sh    <= tx_mem[tx_rp];
                txd_o    <= 1'b0;   // start bit
            end else if (tx_state == TX_ACTIVE) begin
                tx_cyc <= tx_cyc + 6'd1;
                if (tx_cyc == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= TX_IDLE;
                        txd_o    <= 1'b1;   // stop bit finished, line idle
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8) begin
                            txd_o <= 1'b1;  // stop bit
                        end else begin
                            txd_o <= tx_sh[0];
                            tx_sh <= {1'b0, tx_sh[7:1]};
                        end
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    rx_state_t  rx_state;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_sync1, rx_sync, rx_prev;
    logic       rx_push;
    logic       rx_pop;

    assign rx_pop    = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o     = (rx_cnt == 3'd4);
    assign rx_data_o = rx_mem[rx_rp];

    // Frame stop-bit sample logic
    logic rx_stop_sample;
    assign rx_stop_sample = (rx_state == RX_ACTIVE) && (rx_cyc == 6'd31) && (rx_bit == 4'd9);
    assign rx_push = rx_stop_sample && rx_sync && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp     <= 2'd0;
            rx_rp     <= 2'd0;
            rx_cnt    <= 3'd0;
            rx_state  <= RX_IDLE;
            rx_cyc    <= 6'd0;
            rx_bit    <= 4'd0;
            rx_sh     <= 8'd0;
            rx_sync1  <= 1'b1;
            rx_sync   <= 1'b1;
            rx_prev   <= 1'b1;
        end else begin
            // input synchroniser
            rx_sync1 <= rxd_i;
            rx_sync  <= rx_sync1;
            rx_prev  <= rx_sync;

            // FIFO write
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            // FIFO read
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            // FIFO count update
            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;

            // Frame receiver
            if (rx_state == RX_IDLE) begin
                if (!rx_sync && rx_prev) begin
                    rx_state <= RX_ACTIVE;
                    rx_cyc   <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_cyc <= rx_cyc + 6'd1;
                if (rx_cyc == 6'd31) begin
                    if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                        rx_sh <= {rx_sync, rx_sh[7:1]};
                    if (rx_bit == 4'd9)
                        rx_state <= RX_IDLE;
                    else
                        rx_bit <= rx_bit + 4'd1;
                end
            end
        end
    end

endmodule
