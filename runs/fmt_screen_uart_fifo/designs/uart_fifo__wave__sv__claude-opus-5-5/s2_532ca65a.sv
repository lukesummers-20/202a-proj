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

    // ---------------- synchronizers ----------------
    logic [1:0] rxd_sync, cts_sync;
    logic rx_s, cts_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
            cts_sync <= 2'b11;
        end else begin
            rxd_sync <= {rxd_sync[0], rxd_i};
            cts_sync <= {cts_sync[0], cts_i};
        end
    end
    assign rx_s  = rxd_sync[1];
    assign cts_s = cts_sync[1];

    // ---------------- TX FIFO ----------------
    logic       tx_pop;
    logic [7:0] tx_head;
    logic       tx_empty, tx_full;

    fifo4 u_txf (
        .clk(clk), .rst(rst),
        .push(tx_wr_i), .din(tx_data_i),
        .pop(tx_pop), .dout(tx_head),
        .empty(tx_empty), .full(tx_full)
    );
    assign tx_full_o = tx_full;

    // ---------------- TX engine ----------------
    typedef enum logic {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t  tx_state;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bits;
    logic [8:0] tx_sh;

    assign tx_pop = (tx_state == TX_IDLE) && !tx_empty && !cts_s;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_cnt   <= '0;
            tx_bits  <= '0;
            tx_sh    <= '1;
            txd_o    <= 1'b1;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        txd_o    <= 1'b0;
                        tx_sh    <= {1'b1, tx_head};
                        tx_cnt   <= '0;
                        tx_bits  <= '0;
                        tx_state <= TX_BUSY;
                    end
                end
                TX_BUSY: begin
                    tx_cnt <= tx_cnt + 6'd1;
                    if (tx_cnt == 6'd63) begin
                        if (tx_bits == 4'd9) begin
                            tx_state <= TX_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            txd_o   <= tx_sh[0];
                            tx_sh   <= {1'b1, tx_sh[8:1]};
                            tx_bits <= tx_bits + 4'd1;
                        end
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ---------------- RX engine ----------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t  rx_state;
    logic [5:0] rx_cnt;
    logic [2:0] rx_bits;
    logic [7:0] rx_sh;
    logic       rx_push;
    logic       rx_full, rx_empty;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_cnt   <= '0;
            rx_bits  <= '0;
            rx_sh    <= '0;
            rx_push  <= 1'b0;
        end else begin
            rx_push <= 1'b0;
            case (rx_state)
                RX_IDLE: begin
                    rx_cnt <= '0;
                    if (!rx_s) rx_state <= RX_START;
                end
                RX_START: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        rx_cnt  <= '0;
                        rx_bits <= '0;
                        if (!rx_s) rx_state <= RX_DATA;
                        else       rx_state <= RX_IDLE;
                    end
                end
                RX_DATA: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd63) begin
                        rx_cnt  <= '0;
                        rx_sh   <= {rx_s, rx_sh[7:1]};
                        rx_bits <= rx_bits + 3'd1;
                        if (rx_bits == 3'd7) rx_state <= RX_STOP;
                    end
                end
                RX_STOP: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd63) begin
                        rx_cnt   <= '0;
                        rx_push  <= rx_s;
                        rx_state <= RX_IDLE;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    fifo4 u_rxf (
        .clk(clk), .rst(rst),
        .push(rx_push), .din(rx_sh),
        .pop(rx_rd_i && !rx_empty), .dout(rx_data_o),
        .empty(rx_empty), .full(rx_full)
    );
    assign rx_empty_o = rx_empty;
    assign rts_o      = rx_full;

endmodule

module fifo4 (
    input  logic       clk,
    input  logic       rst,
    input  logic       push,
    input  logic [7:0] din,
    input  logic       pop,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] count;
    logic do_push, do_pop;

    assign empty   = (count == 3'd0);
    assign full    = (count == 3'd4);
    assign do_pop  = pop && !empty;
    assign do_push = push && (!full || do_pop);
    assign dout    = mem[rp];

    always_ff @(posedge clk) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            wp    <= '0;
            rp    <= '0;
            count <= '0;
        end else begin
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            case ({do_push, do_pop})
                2'b10:   count <= count + 3'd1;
                2'b01:   count <= count - 3'd1;
                default: count <= count;
            endcase
        end
    end
endmodule
