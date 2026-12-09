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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_ACTIVE = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    state_t     txs;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    logic tx_pop, tx_push;
    assign tx_pop  = (txs == S_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_push = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o = (tx_cnt == 3'd4);

    // ---------------- Receive side ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    state_t     rxs;
    logic [5:0] rx_c;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_pop, rx_push;
    assign rx_pop  = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_push = (rxs == S_ACTIVE) && (rx_c == 6'd31) && (rx_bit == 4'd9) && (rx_cnt != 3'd4);

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];

    // ---------------- Sequential logic ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            txs     <= S_IDLE;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
            txd_o   <= 1'b1;

            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
            rxs     <= S_IDLE;
            rx_c    <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            // ---- TX FIFO ----
            if (tx_push) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) begin
                tx_rp <= tx_rp + 2'd1;
            end
            if (tx_push && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (tx_pop && !tx_push)
                tx_cnt <= tx_cnt - 3'd1;

            // ---- TX frame generator ----
            if (txs == S_IDLE) begin
                if (tx_pop) begin
                    txs     <= S_ACTIVE;
                    txd_o   <= 1'b0;          // start bit
                    tx_tick <= 6'd0;
                    tx_bit  <= 4'd0;
                    tx_sh   <= txmem[tx_rp];
                end
            end else begin
                if (tx_tick == 6'd63) begin
                    tx_tick <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        txs   <= S_IDLE;
                        txd_o <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8)
                            txd_o <= 1'b1;    // stop bit
                        else
                            txd_o <= tx_sh[0];
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end
                end else begin
                    tx_tick <= tx_tick + 6'd1;
                end
            end

            // ---- RX FIFO ----
            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (rx_pop && !rx_push)
                rx_cnt <= rx_cnt - 3'd1;

            // ---- RX frame receiver ----
            if (rxs == S_IDLE) begin
                if (!rxd_i) begin
                    rxs    <= S_ACTIVE;
                    rx_c   <= 6'd0;
                    rx_bit <= 4'd0;
                end
            end else begin
                rx_c <= rx_c + 6'd1;
                if (rx_c == 6'd31) begin
                    if (rx_bit == 4'd9) begin
                        // stop bit sampled; frame complete
                        rxs <= S_IDLE;
                    end else begin
                        rx_bit <= rx_bit + 4'd1;
                        if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                            rx_sh <= {rxd_i, rx_sh[7:1]};
                    end
                end
            end
        end
    end

endmodule
