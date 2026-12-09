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
    logic [7:0] txmem [0:3];
    logic [1:0] t_wp, t_rp;
    logic [2:0] t_cnt;

    // ---------------- TX engine ----------------
    logic       t_busy;
    logic [5:0] t_tick;
    logic [3:0] t_bit;
    logic [8:0] t_sh;

    logic t_wr, t_pop;
    always_comb begin
        t_wr  = tx_wr_i && (t_cnt != 3'd4);
        t_pop = !t_busy && !cts_i && (t_cnt != 3'd0);
    end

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
            if (t_wr) begin
                txmem[t_wp] <= tx_data_i;
                t_wp <= t_wp + 2'd1;
            end
            if (t_pop) t_rp <= t_rp + 2'd1;
            t_cnt <= t_cnt + {2'b0, t_wr} - {2'b0, t_pop};

            if (!t_busy) begin
                if (t_pop) begin
                    t_busy <= 1'b1;
                    txd_o  <= 1'b0;
                    t_sh   <= {1'b1, txmem[t_rp]};
                    t_tick <= 6'd0;
                    t_bit  <= 4'd0;
                end else begin
                    txd_o <= 1'b1;
                end
            end else begin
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

    assign tx_full_o = (t_cnt == 3'd4);

    // ---------------- RX FIFO ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] r_wp, r_rp;
    logic [2:0] r_cnt;

    // ---------------- RX engine ----------------
    typedef enum logic [1:0] {R_IDLE, R_START, R_DATA} rx_state_t;
    rx_state_t  r_state;
    logic       rs1, rs2;
    logic [5:0] r_tick;
    logic [3:0] r_bit;
    logic [7:0] r_sh;
    logic [7:0] r_pdata;
    logic       r_pend;
    logic [5:0] r_pcnt;

    logic r_wr, r_rd;
    always_comb begin
        r_wr = r_pend && (r_pcnt == 6'd47) && (r_cnt != 3'd4);
        r_rd = rx_rd_i && (r_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rs1     <= 1'b1;
            rs2     <= 1'b1;
            r_state <= R_IDLE;
            r_tick  <= 6'd0;
            r_bit   <= 4'd0;
            r_sh    <= 8'd0;
            r_pdata <= 8'd0;
            r_pend  <= 1'b0;
            r_pcnt  <= 6'd0;
            r_wp    <= 2'd0;
            r_rp    <= 2'd0;
            r_cnt   <= 3'd0;
        end else begin
            rs1 <= rxd_i;
            rs2 <= rs1;

            // FIFO write / read
            if (r_wr) begin
                rxmem[r_wp] <= r_pdata;
                r_wp <= r_wp + 2'd1;
            end
            if (r_rd) r_rp <= r_rp + 2'd1;
            r_cnt <= r_cnt + {2'b0, r_wr} - {2'b0, r_rd};

            // delayed store pending
            if (r_pend) begin
                r_pcnt <= r_pcnt + 6'd1;
                if (r_pcnt == 6'd47) r_pend <= 1'b0;
            end

            case (r_state)
                R_IDLE: begin
                    if (!rs2) begin
                        r_state <= R_START;
                        r_tick  <= 6'd0;
                    end
                end
                R_START: begin
                    if (r_tick == 6'd30) begin
                        if (!rs2) begin
                            r_state <= R_DATA;
                            r_tick  <= 6'd0;
                            r_bit   <= 4'd0;
                        end else begin
                            r_state <= R_IDLE;
                        end
                    end else begin
                        r_tick <= r_tick + 6'd1;
                    end
                end
                R_DATA: begin
                    r_tick <= r_tick + 6'd1;
                    if (r_tick == 6'd63) begin
                        if (r_bit < 4'd8) begin
                            r_sh  <= {rs2, r_sh[7:1]};
                            r_bit <= r_bit + 4'd1;
                        end else begin
                            r_state <= R_IDLE;
                            if (rs2) begin
                                r_pend  <= 1'b1;
                                r_pcnt  <= 6'd0;
                                r_pdata <= r_sh;
                            end
                        end
                    end
                end
                default: r_state <= R_IDLE;
            endcase
        end
    end

    assign rx_empty_o = (r_cnt == 3'd0);
    assign rts_o      = (r_cnt == 3'd4);
    assign rx_data_o  = rxmem[r_rp];

endmodule
