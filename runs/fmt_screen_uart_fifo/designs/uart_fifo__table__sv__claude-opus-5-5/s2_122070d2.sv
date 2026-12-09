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
    logic [1:0] cts_sync;
    logic [1:0] rxd_sync;
    always_ff @(posedge clk) begin
        if (rst) begin
            cts_sync <= 2'b11;
            rxd_sync <= 2'b11;
        end else begin
            cts_sync <= {cts_sync[0], cts_i};
            rxd_sync <= {rxd_sync[0], rxd_i};
        end
    end
    logic cts_s, rx_s;
    assign cts_s = cts_sync[1];
    assign rx_s  = rxd_sync[1];

    // ---------------- transmit FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_push, tx_pop;

    // ---------------- transmitter ----------------
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bitn;
    logic [9:0] tx_sh;
    logic       txd_r;

    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop    = !tx_busy && !cts_s && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= '0;
            tx_rp   <= '0;
            tx_cnt  <= '0;
            tx_busy <= 1'b0;
            tx_tick <= '0;
            tx_bitn <= '0;
            tx_sh   <= '1;
            txd_r   <= 1'b1;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_pop})
                2'b10: tx_cnt <= tx_cnt + 3'd1;
                2'b01: tx_cnt <= tx_cnt - 3'd1;
                default: ;
            endcase

            if (tx_pop) begin
                tx_busy <= 1'b1;
                tx_tick <= '0;
                tx_bitn <= '0;
                tx_sh   <= {1'b1, tx_mem[tx_rp], 1'b0};
                txd_r   <= 1'b0;
            end else if (tx_busy) begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    if (tx_bitn == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_r   <= 1'b1;
                    end else begin
                        tx_bitn <= tx_bitn + 4'd1;
                        tx_sh   <= {1'b1, tx_sh[9:1]};
                        txd_r   <= tx_sh[1];
                    end
                end
            end else begin
                txd_r <= 1'b1;
            end
        end
    end

    // ---------------- receive FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push, rx_pop;
    logic [7:0] rx_byte;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    // ---------------- receiver ----------------
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t  rx_state;
    logic [5:0] rx_tick;
    logic [2:0] rx_bitn;
    logic [7:0] rx_sh;

    always_comb begin
        rx_push = 1'b0;
        rx_byte = rx_sh;
        if (rx_state == RX_STOP && rx_tick == 6'd63 && rx_s && rx_cnt != 3'd4)
            rx_push = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_tick  <= '0;
            rx_bitn  <= '0;
            rx_sh    <= '0;
            rx_wp    <= '0;
            rx_rp    <= '0;
            rx_cnt   <= '0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_byte;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
                2'b10: rx_cnt <= rx_cnt + 3'd1;
                2'b01: rx_cnt <= rx_cnt - 3'd1;
                default: ;
            endcase

            case (rx_state)
                RX_IDLE: begin
                    rx_tick <= '0;
                    if (!rx_s) rx_state <= RX_START;
                end
                RX_START: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == 6'd30) begin
                        rx_tick <= '0;
                        rx_bitn <= '0;
                        rx_state <= rx_s ? RX_IDLE : RX_DATA;
                    end
                end
                RX_DATA: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == 6'd63) begin
                        rx_sh   <= {rx_s, rx_sh[7:1]};
                        rx_bitn <= rx_bitn + 3'd1;
                        if (rx_bitn == 3'd7) rx_state <= RX_STOP;
                    end
                end
                RX_STOP: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == 6'd63) begin
                        rx_tick  <= '0;
                        rx_state <= RX_IDLE;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
