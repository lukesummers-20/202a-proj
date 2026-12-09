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
    logic [7:0]  tx_mem [0:3];
    logic [1:0]  tx_wp, tx_rp;
    logic [2:0]  tx_cnt;
    logic [7:0]  tx_sh;
    logic [5:0]  tx_cc;
    logic [3:0]  tx_bi;
    tx_state_t   tx_st;
    logic        tx_last_end;
    logic        tx_start;

    always_comb begin
        tx_last_end = (tx_st == T_BUSY) && (tx_cc == 6'd63) && (tx_bi == 4'd9);
        tx_start    = ((tx_st == T_IDLE) || tx_last_end) && !cts_i && (tx_cnt != 3'd0);
        tx_full_o   = (tx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_st  <= T_IDLE;
            txd_o  <= 1'b1;
            tx_cc  <= 6'd0;
            tx_bi  <= 4'd0;
            tx_sh  <= 8'd0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_start) tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + {2'd0, tx_wr_i} - {2'd0, tx_start};

            if (tx_start) begin
                tx_st <= T_BUSY;
                tx_bi <= 4'd0;
                tx_cc <= 6'd0;
                txd_o <= 1'b0;
                tx_sh <= tx_mem[tx_rp];
            end else if (tx_last_end) begin
                tx_st <= T_IDLE;
                txd_o <= 1'b1;
            end else if (tx_st == T_BUSY) begin
                tx_cc <= tx_cc + 6'd1;
                if (tx_cc == 6'd63) begin
                    tx_bi <= tx_bi + 4'd1;
                    if (tx_bi < 4'd8) begin
                        txd_o <= tx_sh[0];
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end else begin
                        txd_o <= 1'b1; // stop bit
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic       rxd_m, rxd_s;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic [7:0] rx_sh;
    logic [5:0] rx_cc;
    logic [3:0] rx_bi;
    rx_state_t  rx_st;
    logic       rx_push, rx_pop;

    always_comb begin
        rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
        rx_push    = (rx_st == R_BUSY) && (rx_cc == 6'd31) && (rx_bi == 4'd9)
                     && rxd_s && (rx_cnt != 3'd4);
        rx_empty_o = (rx_cnt == 3'd0);
        rts_o      = (rx_cnt == 3'd4);
        rx_data_o  = rx_mem[rx_rp];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_m  <= 1'b1;
            rxd_s  <= 1'b1;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_sh  <= 8'd0;
            rx_cc  <= 6'd0;
            rx_bi  <= 4'd0;
            rx_st  <= R_IDLE;
        end else begin
            rxd_m <= rxd_i;
            rxd_s <= rxd_m;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'd0, rx_push} - {2'd0, rx_pop};

            if (rx_st == R_IDLE) begin
                if (!rxd_s) begin
                    rx_st <= R_BUSY;
                    rx_cc <= 6'd0;
                    rx_bi <= 4'd0;
                end
            end else begin
                rx_cc <= rx_cc + 6'd1;
                if (rx_cc == 6'd31) begin
                    if (rx_bi == 4'd0 && rxd_s) begin
                        rx_st <= R_IDLE;          // false start
                    end else if (rx_bi >= 4'd1 && rx_bi <= 4'd8) begin
                        rx_sh <= {rxd_s, rx_sh[7:1]};
                    end else if (rx_bi == 4'd9) begin
                        rx_st <= R_IDLE;          // stop bit sampled
                    end
                end
                if (rx_cc == 6'd63) rx_bi <= rx_bi + 4'd1;
            end
        end
    end

endmodule
