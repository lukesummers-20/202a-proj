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

    typedef enum logic {T_IDLE = 1'b0, T_BUSY = 1'b1} tstate_t;
    typedef enum logic {R_IDLE = 1'b0, R_RECV = 1'b1} rstate_t;

    // TX FIFO
    logic [7:0] tmem [4];
    logic [1:0] t_wp, t_rp;
    logic [2:0] t_cnt;

    // TX engine
    tstate_t    tstate;
    logic [5:0] t_bc;
    logic [3:0] t_idx;
    logic [8:0] t_sh;
    logic       txd_r;

    logic t_start, t_push;
    assign t_start = (tstate == T_IDLE) && !cts_i && (t_cnt != 3'd0);
    assign t_push  = tx_wr_i && (t_cnt != 3'd4);

    assign tx_full_o = (t_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            t_wp   <= 2'd0;
            t_rp   <= 2'd0;
            t_cnt  <= 3'd0;
            tstate <= T_IDLE;
            t_bc   <= 6'd0;
            t_idx  <= 4'd0;
            t_sh   <= 9'h1FF;
            txd_r  <= 1'b1;
        end else begin
            if (t_push) begin
                tmem[t_wp] <= tx_data_i;
                t_wp       <= t_wp + 2'd1;
            end
            if (t_start) t_rp <= t_rp + 2'd1;
            case ({t_push, t_start})
                2'b10:   t_cnt <= t_cnt + 3'd1;
                2'b01:   t_cnt <= t_cnt - 3'd1;
                default: t_cnt <= t_cnt;
            endcase

            case (tstate)
                T_IDLE: begin
                    txd_r <= 1'b1;
                    if (t_start) begin
                        tstate <= T_BUSY;
                        txd_r  <= 1'b0;
                        t_sh   <= {1'b1, tmem[t_rp]};
                        t_bc   <= 6'd0;
                        t_idx  <= 4'd0;
                    end
                end
                T_BUSY: begin
                    t_bc <= t_bc + 6'd1;
                    if (t_bc == 6'd63) begin
                        if (t_idx == 4'd9) begin
                            tstate <= T_IDLE;
                            txd_r  <= 1'b1;
                        end else begin
                            t_idx <= t_idx + 4'd1;
                            txd_r <= t_sh[0];
                            t_sh  <= {1'b1, t_sh[8:1]};
                        end
                    end
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // RX
    logic [7:0] rmem [4];
    logic [1:0] r_wp, r_rp;
    logic [2:0] r_cnt;

    logic       rx_m, rx_s;
    rstate_t    rstate;
    logic [5:0] r_bc;
    logic [3:0] r_idx;
    logic [7:0] r_sh;

    logic r_push, r_pop;
    assign r_pop = rx_rd_i && (r_cnt != 3'd0);

    assign rx_empty_o = (r_cnt == 3'd0);
    assign rts_o      = (r_cnt == 3'd4);
    assign rx_data_o  = rmem[r_rp];

    always_comb begin
        r_push = 1'b0;
        if (rstate == R_RECV && r_bc == 6'd0 && r_idx == 4'd9 && r_cnt != 3'd4)
            r_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_m   <= 1'b1;
            rx_s   <= 1'b1;
            rstate <= R_IDLE;
            r_bc   <= 6'd0;
            r_idx  <= 4'd0;
            r_sh   <= 8'd0;
            r_wp   <= 2'd0;
            r_rp   <= 2'd0;
            r_cnt  <= 3'd0;
        end else begin
            rx_m <= rxd_i;
            rx_s <= rx_m;

            if (r_push) begin
                rmem[r_wp] <= r_sh;
                r_wp       <= r_wp + 2'd1;
            end
            if (r_pop) r_rp <= r_rp + 2'd1;
            case ({r_push, r_pop})
                2'b10:   r_cnt <= r_cnt + 3'd1;
                2'b01:   r_cnt <= r_cnt - 3'd1;
                default: r_cnt <= r_cnt;
            endcase

            case (rstate)
                R_IDLE: begin
                    if (!rx_s) begin
                        rstate <= R_RECV;
                        r_bc   <= 6'd31;
                        r_idx  <= 4'd0;
                    end
                end
                R_RECV: begin
                    if (r_bc == 6'd0) begin
                        r_bc <= 6'd63;
                        if (r_idx >= 4'd1 && r_idx <= 4'd8)
                            r_sh <= {rx_s, r_sh[7:1]};
                        if (r_idx == 4'd9)
                            rstate <= R_IDLE;
                        else
                            r_idx <= r_idx + 4'd1;
                    end else begin
                        r_bc <= r_bc - 6'd1;
                    end
                end
                default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule
