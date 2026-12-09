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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txmem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic [7:0] tx_sh;
    logic [5:0] tx_cyc;
    logic [3:0] tx_idx;
    tx_state_t  tx_st;
    logic       tx_start;
    logic       tx_push;

    always_comb begin
        tx_full_o = (tx_cnt == 3'd4);
        tx_push   = tx_wr_i;
        tx_start  = (tx_st == T_IDLE) && !cts_i && (tx_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_st  <= T_IDLE;
            txd_o  <= 1'b1;
            tx_cyc <= 6'd0;
            tx_idx <= 4'd0;
            tx_sh  <= 8'd0;
        end else begin
            if (tx_push) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp        <= tx_wp + 2'd1;
            end
            if (tx_st == T_IDLE) begin
                if (tx_start) begin
                    tx_st  <= T_BUSY;
                    tx_sh  <= txmem[tx_rp];
                    tx_rp  <= tx_rp + 2'd1;
                    txd_o  <= 1'b0;
                    tx_cyc <= 6'd0;
                    tx_idx <= 4'd0;
                end
            end else begin
                tx_cyc <= tx_cyc + 6'd1;
                if (tx_cyc == 6'd63) begin
                    if (tx_idx == 4'd9) begin
                        tx_st <= T_IDLE;
                        txd_o <= 1'b1;
                    end else begin
                        tx_idx <= tx_idx + 4'd1;
                        if (tx_idx < 4'd8)
                            txd_o <= tx_sh[tx_idx[2:0]];
                        else
                            txd_o <= 1'b1;
                    end
                end
            end
            tx_cnt <= tx_cnt + {2'b0, tx_push} - {2'b0, tx_start};
        end
    end

    // ---------------- Receive side ----------------
    logic       rxs1, rxs2;
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic [7:0] rx_sh;
    logic [5:0] rx_cyc;
    logic [3:0] rx_idx;
    rx_state_t  rx_st;
    logic       rx_samp;
    logic       rx_push;

    always_comb begin
        rx_samp   = (rx_st == R_BUSY) && (rx_cyc == 6'd31);
        rx_push   = rx_samp && (rx_idx == 4'd9) && (rxs2 == 1'b1) && (rx_cnt != 3'd4);
        rx_empty_o = (rx_cnt == 3'd0);
        rts_o      = (rx_cnt == 3'd4);
        rx_data_o  = rxmem[rx_rp];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1   <= 1'b1;
            rxs2   <= 1'b1;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_sh  <= 8'd0;
            rx_cyc <= 6'd0;
            rx_idx <= 4'd0;
            rx_st  <= R_IDLE;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;

            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp        <= rx_wp + 2'd1;
            end
            if (rx_rd_i)
                rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b0, rx_push} - {2'b0, rx_rd_i};

            if (rx_st == R_IDLE) begin
                if (rxs2 == 1'b0) begin
                    rx_st  <= R_BUSY;
                    rx_cyc <= 6'd0;
                    rx_idx <= 4'd0;
                end
            end else begin
                rx_cyc <= rx_cyc + 6'd1;
                if (rx_samp) begin
                    if (rx_idx == 4'd0) begin
                        if (rxs2 == 1'b1)
                            rx_st <= R_IDLE;      // false start
                        else
                            rx_idx <= 4'd1;
                    end else if (rx_idx < 4'd9) begin
                        rx_sh[rx_idx[2:0] - 3'd1] <= rxs2;
                        rx_idx <= rx_idx + 4'd1;
                    end else begin
                        rx_st <= R_IDLE;          // stop bit sampled
                    end
                end
            end
        end
    end

endmodule
