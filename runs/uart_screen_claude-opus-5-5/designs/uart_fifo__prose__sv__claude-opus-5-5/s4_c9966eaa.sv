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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_pop;

    // ---------------- TX engine ----------------
    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t  tx_st;
    logic [8:0] tx_sh;     // data bits + stop bit
    logic [3:0] tx_bit;
    logic [5:0] tx_cyc;
    logic       cts_s1, cts_s2;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_pop    = (tx_st == TX_IDLE) && (tx_cnt != 3'd0) && !cts_s2;

    always_ff @(posedge clk) begin
        if (rst) begin
            cts_s1 <= 1'b1;
            cts_s2 <= 1'b1;
        end else begin
            cts_s1 <= cts_i;
            cts_s2 <= cts_s1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= '0;
            tx_rp  <= '0;
            tx_cnt <= '0;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_wr_i, tx_pop})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st  <= TX_IDLE;
            txd_o  <= 1'b1;
            tx_sh  <= '1;
            tx_bit <= '0;
            tx_cyc <= '0;
        end else begin
            case (tx_st)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        txd_o  <= 1'b0;               // start bit
                        tx_sh  <= {1'b1, tx_mem[tx_rp]};
                        tx_bit <= '0;
                        tx_cyc <= '0;
                        tx_st  <= TX_BUSY;
                    end
                end
                TX_BUSY: begin
                    if (tx_cyc == 6'd63) begin
                        tx_cyc <= '0;
                        if (tx_bit == 4'd9) begin
                            txd_o <= 1'b1;
                            tx_st <= TX_IDLE;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            txd_o  <= tx_sh[0];
                            tx_sh  <= {1'b1, tx_sh[8:1]};
                        end
                    end else begin
                        tx_cyc <= tx_cyc + 6'd1;
                    end
                end
                default: tx_st <= TX_IDLE;
            endcase
        end
    end

    // ---------------- RX engine ----------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t  rx_st;
    logic       rx_s1, rx_s2;
    logic [5:0] rx_cyc;
    logic [2:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;
    logic [7:0] rx_push_data;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1 <= 1'b1;
            rx_s2 <= 1'b1;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st        <= RX_IDLE;
            rx_cyc       <= '0;
            rx_bit       <= '0;
            rx_sh        <= '0;
            rx_push      <= 1'b0;
            rx_push_data <= '0;
        end else begin
            rx_push <= 1'b0;
            case (rx_st)
                RX_IDLE: begin
                    rx_cyc <= '0;
                    if (!rx_s2) rx_st <= RX_START;
                end
                RX_START: begin
                    if (rx_cyc == 6'd30) begin
                        rx_cyc <= '0;
                        rx_bit <= '0;
                        rx_st  <= rx_s2 ? RX_IDLE : RX_DATA;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= '0;
                        rx_sh  <= {rx_s2, rx_sh[7:1]};
                        if (rx_bit == 3'd7) rx_st <= RX_STOP;
                        rx_bit <= rx_bit + 3'd1;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= '0;
                        if (rx_s2) begin
                            rx_push      <= 1'b1;
                            rx_push_data <= rx_sh;
                        end
                        rx_st <= RX_IDLE;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                default: rx_st <= RX_IDLE;
            endcase
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_do_push, rx_do_pop;

    assign rx_do_push = rx_push && (rx_cnt != 3'd4);
    assign rx_do_pop  = rx_rd_i && (rx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= '0;
            rx_rp  <= '0;
            rx_cnt <= '0;
        end else begin
            if (rx_do_push) begin
                rx_mem[rx_wp] <= rx_push_data;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_do_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_do_push, rx_do_pop})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rts_o      = (rx_cnt == 3'd4);

endmodule
