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

    // ---------------- Transmit FIFO ----------------
    logic [7:0] txmem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    // ---------------- Transmitter ----------------
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       txd_r;

    logic tx_pop;
    assign tx_pop = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'hFF;
            txd_r   <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp        <= tx_wp + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_wr_i} - {2'b00, tx_pop};

            if (tx_pop) begin
                tx_rp   <= tx_rp + 2'd1;
                tx_sh   <= txmem[tx_rp];
                tx_busy <= 1'b1;
                tx_tick <= 6'd0;
                tx_bit  <= 4'd0;
                txd_r   <= 1'b0;
            end else if (tx_busy) begin
                tx_tick <= tx_tick + 6'd1;
                if (tx_tick == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_r   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_r  <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[7:1]};
                    end
                end
            end
        end
    end

    // ---------------- Receiver ----------------
    typedef enum logic [1:0] {R_IDLE, R_START, R_DATA, R_STOP} rx_state_t;
    rx_state_t  rx_state;

    logic       rxs1, rxs2;
    logic [5:0] rx_tick;
    logic [2:0] rx_bit;
    logic [7:0] rx_sh;

    logic [7:0] rxmem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    logic rx_push, rx_pop;
    assign rx_pop  = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_push = (rx_state == R_STOP) && (rx_tick == 6'd63) && (rx_cnt < 3'd4);

    assign rx_data_o  = rxmem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1     <= 1'b1;
            rxs2     <= 1'b1;
            rx_state <= R_IDLE;
            rx_tick  <= 6'd0;
            rx_bit   <= 3'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs2 <= rxs1;

            case (rx_state)
                R_IDLE: begin
                    rx_tick <= 6'd0;
                    rx_bit  <= 3'd0;
                    if (!rxs2) rx_state <= R_START;
                end
                R_START: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == 6'd31) begin
                        rx_tick <= 6'd0;
                        if (!rxs2) rx_state <= R_DATA;
                        else       rx_state <= R_IDLE;
                    end
                end
                R_DATA: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == 6'd63) begin
                        rx_sh  <= {rxs2, rx_sh[7:1]};
                        rx_bit <= rx_bit + 3'd1;
                        if (rx_bit == 3'd7) rx_state <= R_STOP;
                    end
                end
                R_STOP: begin
                    rx_tick <= rx_tick + 6'd1;
                    if (rx_tick == 6'd63) rx_state <= R_IDLE;
                end
                default: rx_state <= R_IDLE;
            endcase

            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp        <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};
        end
    end

endmodule
