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

    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;

    // ---------------- synchronizers ----------------
    logic [1:0] cts_sync;
    logic [1:0] rxd_sync;
    logic       cts_s, rxd_s;
    assign cts_s = cts_sync[1];
    assign rxd_s = rxd_sync[1];

    always_ff @(posedge clk) begin
        if (rst) begin
            cts_sync <= 2'b11;
            rxd_sync <= 2'b11;
        end else begin
            cts_sync <= {cts_sync[0], cts_i};
            rxd_sync <= {rxd_sync[0], rxd_i};
        end
    end

    // ---------------- TX FIFO + transmitter ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_rd_ptr, tx_wr_ptr;
    logic [2:0] tx_count;
    tx_state_t  tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       tx_start;
    logic       tx_push;
    logic       tx_frame_end;

    assign tx_full_o    = (tx_count == 3'd4);
    assign tx_push      = tx_wr_i && (tx_count != 3'd4);
    assign tx_frame_end = (tx_state == TX_BUSY) && (tx_cnt == 6'd63) && (tx_bit == 4'd9);
    assign tx_start     = ((tx_state == TX_IDLE) || tx_frame_end) &&
                          (tx_count != 3'd0) && !cts_s;

    always_ff @(posedge clk) begin
        if (tx_push) tx_mem[tx_wr_ptr] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_rd_ptr <= '0;
            tx_wr_ptr <= '0;
            tx_count  <= '0;
            tx_state  <= TX_IDLE;
            tx_cnt    <= '0;
            tx_bit    <= '0;
            tx_sh     <= '1;
            txd_o     <= 1'b1;
        end else begin
            if (tx_push) tx_wr_ptr <= tx_wr_ptr + 2'd1;
            if (tx_start) tx_rd_ptr <= tx_rd_ptr + 2'd1;
            case ({tx_push, tx_start})
                2'b10:   tx_count <= tx_count + 3'd1;
                2'b01:   tx_count <= tx_count - 3'd1;
                default: tx_count <= tx_count;
            endcase

            if (tx_start) begin
                tx_state <= TX_BUSY;
                txd_o    <= 1'b0;
                tx_sh    <= {1'b1, tx_mem[tx_rd_ptr]};
                tx_cnt   <= '0;
                tx_bit   <= '0;
            end else if (tx_state == TX_BUSY) begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= '0;
                    if (tx_bit == 4'd9) begin
                        tx_state <= TX_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[8:1]};
                        tx_bit <= tx_bit + 4'd1;
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ---------------- RX receiver + FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_rd_ptr, rx_wr_ptr;
    logic [2:0] rx_count;
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push, rx_pop;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rd_ptr];
    assign rx_pop     = rx_rd_i && (rx_count != 3'd0);
    assign rx_push    = (rx_state == RX_STOP) && (rx_cnt == 6'd63) &&
                        rxd_s && (rx_count != 3'd4);

    always_ff @(posedge clk) begin
        if (rx_push) rx_mem[rx_wr_ptr] <= rx_sh;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_wr_ptr <= '0;
            rx_count  <= '0;
            rx_state  <= RX_IDLE;
            rx_cnt    <= '0;
            rx_bit    <= '0;
            rx_sh     <= '0;
        end else begin
            if (rx_push) rx_wr_ptr <= rx_wr_ptr + 2'd1;
            if (rx_pop)  rx_rd_ptr <= rx_rd_ptr + 2'd1;
            case ({rx_push, rx_pop})
                2'b10:   rx_count <= rx_count + 3'd1;
                2'b01:   rx_count <= rx_count - 3'd1;
                default: rx_count <= rx_count;
            endcase

            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_s) begin
                        rx_state <= RX_START;
                        rx_cnt   <= '0;
                        rx_bit   <= '0;
                    end
                end
                RX_START: begin
                    if (rx_cnt == 6'd31) begin
                        rx_cnt   <= '0;
                        rx_bit   <= '0;
                        rx_state <= RX_DATA;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt <= '0;
                        rx_sh  <= {rxd_s, rx_sh[7:1]};
                        if (rx_bit == 4'd7) begin
                            rx_state <= RX_STOP;
                        end
                        rx_bit <= rx_bit + 4'd1;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt   <= '0;
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
