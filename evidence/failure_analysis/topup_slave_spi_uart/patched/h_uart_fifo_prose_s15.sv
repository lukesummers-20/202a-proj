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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

    state_t      tx_state;
    state_t      rx_state;

    // ---------------- Transmit side ----------------
    logic [7:0]  tx_mem [0:3];
    logic [1:0]  tx_wp;
    logic [1:0]  tx_rp;
    logic [2:0]  tx_cnt;
    logic [5:0]  tx_tick;
    logic [3:0]  tx_bit;
    logic [7:0]  tx_sh;
    logic        tx_pop;

    assign tx_pop    = (tx_state == S_IDLE) && (tx_cnt != 3'd0) && !cts_i;
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= S_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_tick  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end

            if (tx_wr_i && !tx_pop && tx_cnt != 3'd4)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_pop)
                tx_cnt <= tx_cnt - 3'd1;

            if (tx_state == S_IDLE) begin
                if (tx_pop) begin
                    tx_state <= S_BUSY;
                    tx_sh    <= tx_mem[tx_rp];
                    tx_rp    <= tx_rp + 2'd1;
                    tx_tick  <= 6'd0;
                    tx_bit   <= 4'd0;
                end
            end else begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit == 4'd9)
                        tx_state <= S_IDLE;
                end
            end
        end
    end

    always_comb begin
        if (tx_state == S_IDLE)
            txd_o = 1'b1;
        else if (tx_bit == 4'd0)
            txd_o = 1'b0;
        else if (tx_bit == 4'd9)
            txd_o = 1'b1;
        else
            txd_o = tx_sh[tx_bit - 4'd1];
    end

    // ---------------- Receive side ----------------
    logic [7:0]  rx_mem [0:3];
    logic [1:0]  rx_wp;
    logic [1:0]  rx_rp;
    logic [2:0]  rx_cnt;
    logic [5:0]  rx_tick;
    logic [3:0]  rx_bit;
    logic [7:0]  rx_sh;
    logic        rx_push;

    assign rx_push    = (rx_state == S_BUSY) && (rx_tick == 6'd31) &&
                        (rx_bit == 4'd9) && (rx_cnt != 3'd4);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= S_IDLE;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_rd_i && !rx_empty_o)
                rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_rd_i)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_rd_i && !rx_empty_o)
                rx_cnt <= rx_cnt - 3'd1;

            if (rx_state == S_IDLE) begin
                if (rxd_i == 1'b0) begin
                    rx_state <= S_BUSY;
                    rx_tick  <= 6'd1;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_tick <= rx_tick + 6'd1;
                if (rx_tick == 6'd31 && rx_bit >= 4'd1 && rx_bit <= 4'd8)
                    rx_sh <= {rxd_i, rx_sh[7:1]};
                if (rx_tick == 6'd31 && rx_bit == 4'd9) rx_state <= S_IDLE; if (rx_tick == 6'd63) begin
                    rx_bit <= rx_bit + 4'd1;
                    if (rx_bit == 4'd9)
                        rx_state <= S_IDLE;
                end
            end
        end
    end

endmodule
