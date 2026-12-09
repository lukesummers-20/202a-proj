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

    // ---------------- TX FIFO ----------------
    logic [7:0] txm [0:3];
    logic [1:0] t_wp, t_rp;
    logic [2:0] t_cnt;

    // ---------------- TX engine ----------------
    logic       t_busy;
    logic [5:0] t_tick;
    logic [3:0] t_bit;
    logic [8:0] t_sh;

    logic t_end;
    logic t_start;
    logic t_wr_en;

    assign t_end   = t_busy && (t_tick == 6'd63) && (t_bit == 4'd9);
    assign t_start = (!t_busy || t_end) && !cts_i && (t_cnt != 3'd0);
    assign t_wr_en = tx_wr_i && (t_cnt != 3'd4);

    assign tx_full_o = (t_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            t_wp   <= 2'd0;
            t_rp   <= 2'd0;
            t_cnt  <= 3'd0;
            t_busy <= 1'b0;
            t_tick <= 6'd0;
            t_bit  <= 4'd0;
            t_sh   <= 9'h1FF;
            txd_o  <= 1'b1;
        end else begin
            if (t_wr_en) begin
                txm[t_wp] <= tx_data_i;
                t_wp      <= t_wp + 2'd1;
            end
            if (t_start) begin
                t_rp <= t_rp + 2'd1;
            end
            case ({t_wr_en, t_start})
                2'b10:   t_cnt <= t_cnt + 3'd1;
                2'b01:   t_cnt <= t_cnt - 3'd1;
                default: t_cnt <= t_cnt;
            endcase

            if (t_start) begin
                t_busy <= 1'b1;
                t_tick <= 6'd0;
                t_bit  <= 4'd0;
                t_sh   <= {1'b1, txm[t_rp]};
                txd_o  <= 1'b0;
            end else if (t_busy) begin
                t_tick <= t_tick + 6'd1;
                if (t_tick == 6'd63) begin
                    if (t_bit == 4'd9) begin
                        t_busy <= 1'b0;
                        txd_o  <= 1'b1;
                    end else begin
                        t_bit <= t_bit + 4'd1;
                        txd_o <= t_sh[0];
                        t_sh  <= {1'b1, t_sh[8:1]};
                    end
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] r_wp, r_rp;
    logic [2:0] r_cnt;

    assign rx_data_o  = rxm[r_rp];
    assign rx_empty_o = (r_cnt == 3'd0);
    assign rts_o      = (r_cnt == 3'd4);

    // ---------------- RX engine ----------------
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_RUN = 1'b1} rstate_t;
    rstate_t    r_state;
    logic       s1, s2;
    logic [5:0] r_tick;
    logic [3:0] r_bit;
    logic [7:0] r_sh;

    logic       p_v;
    logic [5:0] p_cnt;
    logic [7:0] p_data;

    logic push, pop;
    assign push = p_v && (p_cnt == 6'd63) && (r_cnt != 3'd4);
    assign pop  = rx_rd_i && (r_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            s1      <= 1'b1;
            s2      <= 1'b1;
            r_state <= R_IDLE;
            r_tick  <= 6'd0;
            r_bit   <= 4'd0;
            r_sh    <= 8'd0;
            p_v     <= 1'b0;
            p_cnt   <= 6'd0;
            p_data  <= 8'd0;
            r_wp    <= 2'd0;
            r_rp    <= 2'd0;
            r_cnt   <= 3'd0;
        end else begin
            s1 <= rxd_i;
            s2 <= s1;

            // FIFO management
            if (push) begin
                rxm[r_wp] <= p_data;
                r_wp      <= r_wp + 2'd1;
            end
            if (pop) begin
                r_rp <= r_rp + 2'd1;
            end
            case ({push, pop})
                2'b10:   r_cnt <= r_cnt + 3'd1;
                2'b01:   r_cnt <= r_cnt - 3'd1;
                default: r_cnt <= r_cnt;
            endcase

            // delayed push of received byte
            if (p_v) begin
                p_cnt <= p_cnt + 6'd1;
                if (p_cnt == 6'd63) p_v <= 1'b0;
            end

            // receive state machine
            case (r_state)
                R_IDLE: begin
                    if (!s2) begin
                        r_state <= R_RUN;
                        r_tick  <= 6'd0;
                        r_bit   <= 4'd0;
                    end
                end
                R_RUN: begin
                    r_tick <= r_tick + 6'd1;
                    if (r_bit == 4'd0) begin
                        if (r_tick == 6'd31) begin
                            if (s2) begin
                                r_state <= R_IDLE;
                            end else begin
                                r_bit  <= 4'd1;
                                r_tick <= 6'd0;
                            end
                        end
                    end else if (r_tick == 6'd63) begin
                        if (r_bit == 4'd9) begin
                            r_state <= R_IDLE;
                            if (s2) begin
                                p_v    <= 1'b1;
                                p_cnt  <= 6'd0;
                                p_data <= r_sh;
                            end
                        end else begin
                            r_sh  <= {s2, r_sh[7:1]};
                            r_bit <= r_bit + 4'd1;
                        end
                    end
                end
                default: r_state <= R_IDLE;
            endcase
        end
    end

endmodule
