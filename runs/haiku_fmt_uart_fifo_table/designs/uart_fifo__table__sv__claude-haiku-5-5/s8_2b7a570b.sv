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

    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [3:0] tx_b;
    logic [5:0] tx_cyc;
    logic [7:0] tx_sh;
    logic       tx_pop;

    assign tx_pop = !tx_busy && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (tx_wr_i) tx_mem[tx_wp] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_b    <= 4'd0;
            tx_cyc  <= 6'd0;
            tx_sh   <= 8'd0;
        end else begin
            if (tx_wr_i) tx_wp <= tx_wp + 2'd1;
            if (tx_pop)  tx_rp <= tx_rp + 2'd1;
            if (tx_wr_i && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_pop)
                tx_cnt <= tx_cnt - 3'd1;

            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    tx_b    <= 4'd0;
                    tx_cyc  <= 6'd0;
                    tx_sh   <= tx_mem[tx_rp];
                end
            end else begin
                tx_cyc <= tx_cyc + 6'd1;
                if (tx_cyc == 6'd63) begin
                    if (tx_b == 4'd9)
                        tx_busy <= 1'b0;
                    else
                        tx_b <= tx_b + 4'd1;
                end
            end
        end
    end

    always_comb begin
        logic [2:0] idx;
        idx = tx_b[2:0] - 3'd1;
        if (!tx_busy)
            txd_o = 1'b1;
        else if (tx_b == 4'd0)
            txd_o = 1'b0;
        else if (tx_b <= 4'd8)
            txd_o = tx_sh[idx];
        else
            txd_o = 1'b1;
    end

    // ---------------- Receive side ----------------
    logic       rxd_ff1;
    logic       rx_s;
    rx_state_t  rx_state;
    logic [5:0] rx_cyc;
    logic [2:0] rx_b;
    logic [7:0] rx_sh;
    logic       rx_store;
    logic       rx_push;
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    always_ff @(posedge clk) begin
        rxd_ff1 <= rxd_i;
        rx_s    <= rxd_ff1;
    end

    assign rx_store = (rx_state == RX_STOP) && (rx_cyc == 6'd63);
    assign rx_push  = rx_store && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rx_push) rx_mem[rx_wp] <= rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_cyc   <= 6'd0;
            rx_b     <= 3'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (!rx_s) begin
                        rx_state <= RX_START;
                        rx_cyc   <= 6'd0;
                    end
                end
                RX_START: begin
                    rx_cyc <= rx_cyc + 6'd1;
                    if (rx_cyc == 6'd31) begin
                        rx_cyc <= 6'd0;
                        rx_b   <= 3'd0;
                        if (rx_s)
                            rx_state <= RX_IDLE;
                        else
                            rx_state <= RX_DATA;
                    end
                end
                RX_DATA: begin
                    rx_cyc <= rx_cyc + 6'd1;
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= 6'd0;
                        rx_sh  <= {rx_s, rx_sh[7:1]};
                        rx_b   <= rx_b + 3'd1;
                        if (rx_b == 3'd7)
                            rx_state <= RX_STOP;
                    end
                end
                RX_STOP: begin
                    rx_cyc <= rx_cyc + 6'd1;
                    if (rx_cyc == 6'd63) begin
                        rx_cyc   <= 6'd0;
                        rx_state <= RX_IDLE;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase

            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_rd_i) rx_rp <= rx_rp + 2'd1;
            if (rx_push && !rx_rd_i)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_rd_i)
                rx_cnt <= rx_cnt - 3'd1;
        end
    end

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

endmodule
