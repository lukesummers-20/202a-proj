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

    typedef enum logic {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    // input synchronizers
    logic [1:0] rx_sync;
    logic [1:0] cts_sync;

    // TX FIFO
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wptr, tx_rptr;
    logic [2:0] tx_cnt;

    // TX engine
    tx_state_t  tx_state;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       txd_r;

    logic tx_pop;
    assign tx_pop = (tx_state == T_IDLE) && !cts_sync[1] && (tx_cnt != 3'd0);

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wptr  <= 2'd0;
            tx_rptr  <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= T_IDLE;
            tx_cyc   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 9'h1FF;
            txd_r    <= 1'b1;
            cts_sync <= 2'b11;
        end else begin
            cts_sync <= {cts_sync[0], cts_i};

            if (tx_wr_i) begin
                tx_mem[tx_wptr] <= tx_data_i;
                tx_wptr <= tx_wptr + 2'd1;
            end
            if (tx_pop)
                tx_rptr <= tx_rptr + 2'd1;

            if (tx_wr_i && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!tx_wr_i && tx_pop)
                tx_cnt <= tx_cnt - 3'd1;

            case (tx_state)
                T_IDLE: begin
                    txd_r <= 1'b1;
                    if (tx_pop) begin
                        tx_state <= T_BUSY;
                        tx_sh    <= {1'b1, tx_mem[tx_rptr]};
                        tx_bit   <= 4'd0;
                        tx_cyc   <= 6'd0;
                        txd_r    <= 1'b0;
                    end
                end
                T_BUSY: begin
                    tx_cyc <= tx_cyc + 6'd1;
                    if (tx_cyc == 6'd63) begin
                        if (tx_bit == 4'd9) begin
                            tx_state <= T_IDLE;
                            txd_r    <= 1'b1;
                        end else begin
                            txd_r  <= tx_sh[0];
                            tx_sh  <= {1'b1, tx_sh[8:1]};
                            tx_bit <= tx_bit + 4'd1;
                        end
                    end
                end
                default: tx_state <= T_IDLE;
            endcase
        end
    end

    // RX FIFO
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wptr, rx_rptr;
    logic [2:0] rx_cnt;

    // RX engine
    rx_state_t  rx_state;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    logic rx_push;
    assign rx_push = (rx_state == R_BUSY) && (rx_cyc == 6'd63) && (rx_bit == 4'd9)
                     && (rx_cnt < 3'd4);

    assign rx_data_o  = rx_mem[rx_rptr];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_sync  <= 2'b11;
            rx_wptr  <= 2'd0;
            rx_rptr  <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_state <= R_IDLE;
            rx_cyc   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            rx_sync <= {rx_sync[0], rxd_i};

            if (rx_push) begin
                rx_mem[rx_wptr] <= rx_sh;
                rx_wptr <= rx_wptr + 2'd1;
            end
            if (rx_rd_i)
                rx_rptr <= rx_rptr + 2'd1;

            if (rx_push && !rx_rd_i)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_rd_i)
                rx_cnt <= rx_cnt - 3'd1;

            case (rx_state)
                R_IDLE: begin
                    if (rx_sync[1] == 1'b0) begin
                        rx_state <= R_BUSY;
                        rx_cyc   <= 6'd32;
                        rx_bit   <= 4'd0;
                    end
                end
                R_BUSY: begin
                    rx_cyc <= rx_cyc + 6'd1;
                    if (rx_cyc == 6'd63) begin
                        if (rx_bit == 4'd0) begin
                            if (rx_sync[1] == 1'b1)
                                rx_state <= R_IDLE; // false start
                            else
                                rx_bit <= 4'd1;
                        end else if (rx_bit == 4'd9) begin
                            rx_state <= R_IDLE;
                        end else begin
                            rx_sh  <= {rx_sync[1], rx_sh[7:1]};
                            rx_bit <= rx_bit + 4'd1;
                        end
                    end
                end
                default: rx_state <= R_IDLE;
            endcase
        end
    end

endmodule
