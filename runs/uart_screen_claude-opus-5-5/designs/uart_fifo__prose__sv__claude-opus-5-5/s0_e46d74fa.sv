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
    typedef struct packed {
        logic [1:0] wr;
        logic [1:0] rd;
        logic [2:0] cnt;
    } fifo_ptr_t;

    logic [7:0] tx_mem [0:3];
    fifo_ptr_t  txf;
    logic       tx_pop;
    logic       tx_push;

    assign tx_push   = tx_wr_i && (txf.cnt != 3'd4);
    assign tx_full_o = (txf.cnt == 3'd4);

    // cts synchronizer
    logic cts_m, cts_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            cts_m <= 1'b1;
            cts_s <= 1'b1;
        end else begin
            cts_m <= cts_i;
            cts_s <= cts_m;
        end
    end

    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t  tx_state;
    logic [9:0] tx_sh;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;

    assign tx_pop = (tx_state == TX_IDLE) && (txf.cnt != 3'd0) && !cts_s;
    assign txd_o  = (tx_state == TX_BUSY) ? tx_sh[0] : 1'b1;

    always_ff @(posedge clk) begin
        if (tx_push) tx_mem[txf.wr] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            txf <= '0;
        end else begin
            if (tx_push) txf.wr <= txf.wr + 2'd1;
            if (tx_pop)  txf.rd <= txf.rd + 2'd1;
            case ({tx_push, tx_pop})
                2'b10:   txf.cnt <= txf.cnt + 3'd1;
                2'b01:   txf.cnt <= txf.cnt - 3'd1;
                default: txf.cnt <= txf.cnt;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_sh    <= '1;
            tx_cnt   <= '0;
            tx_bit   <= '0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    if (tx_pop) begin
                        tx_sh    <= {1'b1, tx_mem[txf.rd], 1'b0};
                        tx_cnt   <= '0;
                        tx_bit   <= '0;
                        tx_state <= TX_BUSY;
                    end
                end
                TX_BUSY: begin
                    tx_cnt <= tx_cnt + 6'd1;
                    if (tx_cnt == 6'd63) begin
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_sh  <= {1'b1, tx_sh[9:1]};
                            tx_bit <= tx_bit + 4'd1;
                        end
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ---------------- RX ----------------
    logic rx_m, rx_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_m <= 1'b1;
            rx_s <= 1'b1;
        end else begin
            rx_m <= rxd_i;
            rx_s <= rx_m;
        end
    end

    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [2:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push_req;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_cnt      <= '0;
            rx_bit      <= '0;
            rx_sh       <= '0;
            rx_push_req <= 1'b0;
        end else begin
            rx_push_req <= 1'b0;
            case (rx_state)
                RX_IDLE: begin
                    rx_cnt <= '0;
                    if (!rx_s) rx_state <= RX_START;
                end
                RX_START: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        rx_cnt <= '0;
                        rx_bit <= '0;
                        if (!rx_s) rx_state <= RX_DATA;
                        else       rx_state <= RX_IDLE;
                    end
                end
                RX_DATA: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd63) begin
                        rx_sh  <= {rx_s, rx_sh[7:1]};
                        rx_bit <= rx_bit + 3'd1;
                        if (rx_bit == 3'd7) rx_state <= RX_STOP;
                    end
                end
                RX_STOP: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd63) begin
                        if (rx_s) rx_push_req <= 1'b1;
                        rx_state <= RX_IDLE;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rx_mem [0:3];
    fifo_ptr_t  rxf;
    logic       rx_push, rx_pop;

    assign rx_pop  = rx_rd_i && (rxf.cnt != 3'd0);
    assign rx_push = rx_push_req && (rxf.cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rx_push) rx_mem[rxf.wr] <= rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxf <= '0;
        end else begin
            if (rx_push) rxf.wr <= rxf.wr + 2'd1;
            if (rx_pop)  rxf.rd <= rxf.rd + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rxf.cnt <= rxf.cnt + 3'd1;
                2'b01:   rxf.cnt <= rxf.cnt - 3'd1;
                default: rxf.cnt <= rxf.cnt;
            endcase
        end
    end

    assign rx_data_o  = rx_mem[rxf.rd];
    assign rx_empty_o = (rxf.cnt == 3'd0);
    assign rts_o      = (rxf.cnt == 3'd4);

endmodule
