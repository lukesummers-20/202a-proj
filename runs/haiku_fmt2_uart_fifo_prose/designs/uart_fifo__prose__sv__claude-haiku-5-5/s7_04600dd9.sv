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

    typedef enum logic {T_IDLE, T_BUSY} tx_st_t;
    typedef enum logic {R_IDLE, R_RUN}  rx_st_t;

    // ---------------- Transmit side ----------------
    tx_st_t       tx_st;
    logic [7:0]   tx_mem [0:3];
    logic [1:0]   tx_wp, tx_rp;
    logic [2:0]   tx_cnt_f;
    logic [5:0]   tx_tick;
    logic [3:0]   tx_bit;
    logic [7:0]   tx_sh;
    logic         tx_push, tx_pop;
    logic         tx_bitval;
    logic [2:0]   tx_ix;

    assign tx_push = tx_wr_i && (tx_cnt_f != 3'd4);
    assign tx_pop  = (tx_st == T_IDLE) && !cts_i && (tx_cnt_f != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st    <= T_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt_f <= 3'd0;
            tx_tick  <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) begin
                tx_rp   <= tx_rp + 2'd1;
                tx_sh   <= tx_mem[tx_rp];
                tx_st   <= T_BUSY;
                tx_tick <= 6'd0;
                tx_bit  <= 4'd0;
            end else if (tx_st == T_BUSY) begin
                if (tx_tick == 6'd63) begin
                    tx_tick <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_st <= T_IDLE;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                    end
                end else begin
                    tx_tick <= tx_tick + 6'd1;
                end
            end
            if (tx_push && !tx_pop)
                tx_cnt_f <= tx_cnt_f + 3'd1;
            else if (tx_pop && !tx_push)
                tx_cnt_f <= tx_cnt_f - 3'd1;
        end
    end

    always_comb begin
        tx_ix = tx_bit[2:0] - 3'd1;
        case (tx_bit)
            4'd0:    tx_bitval = 1'b0;
            4'd1,
            4'd2,
            4'd3,
            4'd4,
            4'd5,
            4'd6,
            4'd7,
            4'd8:    tx_bitval = tx_sh[tx_ix];
            default: tx_bitval = 1'b1;
        endcase
        txd_o = (tx_st == T_BUSY) ? tx_bitval : 1'b1;
    end

    assign tx_full_o = (tx_cnt_f == 3'd4);

    // ---------------- Receive side ----------------
    logic         rxd_prev;
    rx_st_t       rx_st;
    logic [5:0]   rx_tick;
    logic [3:0]   rx_bit;
    logic [7:0]   rx_sh;
    logic [7:0]   rx_mem [0:3];
    logic [1:0]   rx_wp, rx_rp;
    logic [2:0]   rx_cnt_f;
    logic         rx_push, rx_pop, rx_stop_done;

    assign rx_stop_done = (rx_st == R_RUN) && (rx_tick == 6'd31) && (rx_bit == 4'd9);
    assign rx_push = rx_stop_done && (rx_cnt_f != 3'd4);
    assign rx_pop  = rx_rd_i && (rx_cnt_f != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_prev <= 1'b1;
            rx_st    <= R_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt_f <= 3'd0;
        end else begin
            rxd_prev <= rxd_i;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            if (rx_push && !rx_pop)
                rx_cnt_f <= rx_cnt_f + 3'd1;
            else if (rx_pop && !rx_push)
                rx_cnt_f <= rx_cnt_f - 3'd1;

            if (rx_st == R_IDLE) begin
                if (rxd_prev && !rxd_i) begin
                    rx_st   <= R_RUN;
                    rx_tick <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_tick == 6'd63)
                    rx_tick <= 6'd0;
                else
                    rx_tick <= rx_tick + 6'd1;

                if (rx_tick == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        rx_bit <= 4'd1;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh  <= {rxd_i, rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                    end else begin
                        rx_st  <= R_IDLE;
                        rx_bit <= 4'd0;
                    end
                end
            end
        end
    end

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt_f == 3'd0);
    assign rts_o      = (rx_cnt_f == 3'd4);

endmodule
