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

    // ---------------- TX ----------------
    logic [7:0] tmem [0:3];
    logic [1:0] t_wp, t_rp;
    logic [2:0] t_cnt;

    logic       t_busy;
    logic [5:0] t_bc;
    logic [3:0] t_bit;
    logic [7:0] t_sh;
    logic       txd_r;

    logic t_start;
    assign t_start = !t_busy && !cts_i && (t_cnt != 3'd0);

    assign tx_full_o = (t_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            t_wp   <= 2'd0;
            t_rp   <= 2'd0;
            t_cnt  <= 3'd0;
            t_busy <= 1'b0;
            t_bc   <= 6'd0;
            t_bit  <= 4'd0;
            t_sh   <= 8'd0;
            txd_r  <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                tmem[t_wp] <= tx_data_i;
                t_wp       <= t_wp + 2'd1;
            end
            if (t_start) t_rp <= t_rp + 2'd1;
            t_cnt <= t_cnt + {2'b00, tx_wr_i} - {2'b00, t_start};

            if (t_start) begin
                t_busy <= 1'b1;
                t_bc   <= 6'd0;
                t_bit  <= 4'd0;
                t_sh   <= tmem[t_rp];
                txd_r  <= 1'b0;
            end else if (t_busy) begin
                t_bc <= t_bc + 6'd1;
                if (t_bc == 6'd63) begin
                    if (t_bit == 4'd9) begin
                        t_busy <= 1'b0;
                        txd_r  <= 1'b1;
                    end else begin
                        t_bit <= t_bit + 4'd1;
                        txd_r <= t_sh[0];
                        t_sh  <= {1'b1, t_sh[7:1]};
                    end
                end
            end
        end
    end

    // ---------------- RX ----------------
    logic [7:0] rmem [0:3];
    logic [1:0] r_wp, r_rp;
    logic [2:0] r_cnt;

    logic       rx_s1, rx_s2;
    logic       r_busy;
    logic [5:0] r_bc;
    logic [3:0] r_bit;
    logic [7:0] r_sh;

    logic r_store;
    logic r_pop;
    logic r_sample;

    assign r_sample = r_busy && (r_bc == 6'd63);
    assign r_store  = r_sample && (r_bit == 4'd9) && (r_cnt != 3'd4);
    assign r_pop    = rx_rd_i && (r_cnt != 3'd0);

    assign rx_data_o  = rmem[r_rp];
    assign rx_empty_o = (r_cnt == 3'd0);
    assign rts_o      = (r_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1  <= 1'b1;
            rx_s2  <= 1'b1;
            r_busy <= 1'b0;
            r_bc   <= 6'd0;
            r_bit  <= 4'd0;
            r_sh   <= 8'd0;
            r_wp   <= 2'd0;
            r_rp   <= 2'd0;
            r_cnt  <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (r_store) begin
                rmem[r_wp] <= r_sh;
                r_wp       <= r_wp + 2'd1;
            end
            if (r_pop) r_rp <= r_rp + 2'd1;
            r_cnt <= r_cnt + {2'b00, r_store} - {2'b00, r_pop};

            if (!r_busy) begin
                if (!rx_s2) begin
                    r_busy <= 1'b1;
                    r_bc   <= 6'd32;
                    r_bit  <= 4'd0;
                end
            end else begin
                r_bc <= r_bc + 6'd1;
                if (r_bc == 6'd63) begin
                    if (r_bit == 4'd9) begin
                        r_busy <= 1'b0;
                    end else begin
                        r_bit <= r_bit + 4'd1;
                        if (r_bit != 4'd0)
                            r_sh <= {rx_s2, r_sh[7:1]};
                    end
                end
            end
        end
    end

endmodule
