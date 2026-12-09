module uart_fifo4 (
    input  logic       clk,
    input  logic       rst,
    input  logic       wr_en,
    input  logic [7:0] wr_data,
    input  logic       rd_en,
    output logic [7:0] rd_data,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] count;
    logic       do_wr;
    logic       do_rd;

    always_comb begin
        full    = (count == 3'd4);
        empty   = (count == 3'd0);
        rd_data = mem[rp];
        do_wr   = wr_en && !full;
        do_rd   = rd_en && !empty;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            wp    <= 2'd0;
            rp    <= 2'd0;
            count <= 3'd0;
        end else begin
            if (do_wr) begin
                mem[wp] <= wr_data;
                wp      <= wp + 2'd1;
            end
            if (do_rd) begin
                rp <= rp + 2'd1;
            end
            count <= count + {2'b00, do_wr} - {2'b00, do_rd};
        end
    end
endmodule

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
    typedef enum logic [1:0] {TX_IDLE, TX_RUN} tx_state_t;
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;

    tx_state_t tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic [7:0] tx_head;
    logic       tx_full;
    logic       tx_empty;
    logic       tx_pop;

    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [2:0] rx_bit;
    logic [7:0] rx_sh;
    logic [7:0] rx_head;
    logic       rx_full;
    logic       rx_empty;
    logic       rx_push;
    logic       rxd_s1;
    logic       rxd_s;

    // Transmit FIFO
    uart_fifo4 u_tx_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (tx_wr_i),
        .wr_data (tx_data_i),
        .rd_en   (tx_pop),
        .rd_data (tx_head),
        .full    (tx_full),
        .empty   (tx_empty)
    );

    // Receive FIFO
    uart_fifo4 u_rx_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (rx_push),
        .wr_data (rx_sh),
        .rd_en   (rx_rd_i),
        .rd_data (rx_head),
        .full    (rx_full),
        .empty   (rx_empty)
    );

    always_comb begin
        tx_full_o  = tx_full;
        rts_o      = rx_full;
        rx_empty_o = rx_empty;
        rx_data_o  = rx_head;
        tx_pop     = (tx_state == TX_IDLE) && !tx_empty && !cts_i;
        rx_push    = (rx_state == RX_STOP) && (rx_cnt == 6'd63) && rxd_s;
    end

    // Input synchroniser for rxd_i
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s  <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s  <= rxd_s1;
        end
    end

    // Transmitter
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
            txd_o    <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_state <= TX_RUN;
                        txd_o    <= 1'b0;
                        tx_sh    <= tx_head;
                        tx_cnt   <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                TX_RUN: begin
                    if (tx_cnt == 6'd63) begin
                        tx_cnt <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_state <= TX_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            if (tx_bit < 4'd8) begin
                                txd_o <= tx_sh[0];
                                tx_sh <= {1'b0, tx_sh[7:1]};
                            end else begin
                                txd_o <= 1'b1;
                            end
                        end
                    end else begin
                        tx_cnt <= tx_cnt + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // Receiver
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 3'd0;
            rx_sh    <= 8'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_s) begin
                        rx_state <= RX_START;
                        rx_cnt   <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_cnt == 6'd31) begin
                        rx_cnt <= 6'd0;
                        if (!rxd_s) begin
                            rx_state <= RX_DATA;
                            rx_bit   <= 3'd0;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt <= 6'd0;
                        rx_sh  <= {rxd_s, rx_sh[7:1]};
                        rx_bit <= rx_bit + 3'd1;
                        if (rx_bit == 3'd7) begin
                            rx_state <= RX_STOP;
                        end
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt   <= 6'd0;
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
