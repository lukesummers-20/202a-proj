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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    tx_state_t  tx_st;
    logic [3:0] tx_bit;
    logic [5:0] tx_tick;
    logic [7:0] tx_sh;
    logic       tx_start;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_start  = (tx_st == T_IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_st  <= T_IDLE;
            tx_bit <= 4'd0;
            tx_tick <= 6'd0;
            tx_sh  <= 8'd0;
            txd_o  <= 1'b1;
        end else begin
            // FIFO write / count
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_wr_i && !tx_start)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_start)
                tx_cnt <= tx_cnt - 3'd1;

            // Frame sequencing
            case (tx_st)
                T_IDLE: begin
                    if (tx_start) begin
                        tx_st   <= T_BUSY;
                        tx_bit  <= 4'd0;
                        tx_tick <= 6'd0;
                        txd_o   <= 1'b0;
                        tx_sh   <= tx_mem[tx_rp];
                        tx_rp   <= tx_rp + 2'd1;
                    end
                end
                T_BUSY: begin
                    if (tx_tick == 6'd63) begin
                        tx_tick <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_st <= T_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            txd_o  <= tx_sh[0];
                            tx_sh  <= {1'b1, tx_sh[7:1]};
                        end
                    end else begin
                        tx_tick <= tx_tick + 6'd1;
                    end
                end
                default: tx_st <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic rxs1, rxs;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs  <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;
        end
    end

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    rx_state_t  rx_st;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_push;
    logic rx_pop;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);

    always_comb begin
        rx_push = 1'b0;
        if ((rx_st == R_BUSY) && (rx_tick == 6'd31) && (rx_bit == 4'd9))
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
            rx_st   <= R_IDLE;
            rx_tick <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            // FIFO push / pop
            if (rx_push && (rx_cnt != 3'd4)) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            if ((rx_push && (rx_cnt != 3'd4)) && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!(rx_push && (rx_cnt != 3'd4)) && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;

            // Frame reception
            case (rx_st)
                R_IDLE: begin
                    if (!rxs) begin
                        rx_st   <= R_BUSY;
                        rx_tick <= 6'd0;
                        rx_bit  <= 4'd0;
                    end
                end
                R_BUSY: begin
                    if (rx_tick == 6'd63) begin
                        rx_tick <= 6'd0;
                        rx_bit  <= rx_bit + 4'd1;
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end

                    if (rx_tick == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            // start bit check: abort on false start
                            if (rxs)
                                rx_st <= R_IDLE;
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh <= {rxs, rx_sh[7:1]};
                        end else begin
                            // stop bit sample: frame done
                            rx_st <= R_IDLE;
                        end
                    end
                end
                default: rx_st <= R_IDLE;
            endcase
        end
    end

endmodule
