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
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;

    logic tx_push, tx_pop;

    typedef enum logic {T_IDLE, T_BUSY} tx_state_t;
    tx_state_t tx_state;

    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    assign tx_full_o = (tx_count == 3'd4);
    assign tx_push   = tx_wr_i && (tx_count != 3'd4);
    assign tx_pop    = (tx_state == T_IDLE) && (tx_count != 3'd0) && !cts_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_count <= 3'd0;
            tx_state <= T_IDLE;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp        <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            tx_count <= tx_count + {2'b00, tx_push} - {2'b00, tx_pop};

            case (tx_state)
                T_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_sh    <= txmem[tx_rp];
                        txd_o    <= 1'b0;
                        tx_state <= T_BUSY;
                        tx_cnt   <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                T_BUSY: begin
                    tx_cnt <= tx_cnt + 6'd1;
                    if (tx_cnt == 6'd63) begin
                        tx_cnt <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_state <= T_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            if (tx_bit == 4'd8) begin
                                txd_o <= 1'b1;
                            end else begin
                                txd_o <= tx_sh[0];
                                tx_sh <= {1'b0, tx_sh[7:1]};
                            end
                        end
                    end
                end
                default: tx_state <= T_IDLE;
            endcase
        end
    end

    // ---------------- RX ----------------
    logic rx_s1, rx_s2;

    typedef enum logic {R_IDLE, R_RUN} rx_state_t;
    rx_state_t rx_state;

    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    logic rx_push, rx_pop;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];
    assign rx_pop     = rx_rd_i && (rx_count != 3'd0);

    always_comb begin
        rx_push = 1'b0;
        if (rx_state == R_RUN && rx_bit == 4'd9 && rx_cnt == 6'd63 && rx_s2 &&
            rx_count != 3'd4)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1    <= 1'b1;
            rx_s2    <= 1'b1;
            rx_state <= R_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp        <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, rx_pop};

            case (rx_state)
                R_IDLE: begin
                    if (!rx_s2) begin
                        rx_state <= R_RUN;
                        rx_cnt   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                R_RUN: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_bit == 4'd0) begin
                        if (rx_cnt == 6'd31) begin
                            rx_cnt <= 6'd0;
                            if (rx_s2) rx_state <= R_IDLE;  // false start
                            else       rx_bit <= 4'd1;
                        end
                    end else if (rx_cnt == 6'd63) begin
                        rx_cnt <= 6'd0;
                        if (rx_bit == 4'd9) begin
                            rx_state <= R_IDLE;   // push handled combinationally
                        end else begin
                            rx_sh  <= {rx_s2, rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end
                end
                default: rx_state <= R_IDLE;
            endcase
        end
    end

endmodule
