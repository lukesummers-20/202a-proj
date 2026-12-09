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
    logic [2:0] tx_cnt;

    logic       tx_busy;
    logic [5:0] tx_baud;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       tx_reg;

    logic tx_start;
    logic tx_pop;
    logic tx_push;

    assign tx_start = !cts_i && (tx_cnt != 3'd0) &&
                      (!tx_busy || (tx_baud == 6'd63 && tx_bit == 4'd9));
    assign tx_pop   = tx_start;
    assign tx_push  = tx_wr_i && (tx_cnt != 3'd4);

    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o     = tx_reg;

    always_ff @(posedge clk) begin
        if (tx_push)
            txmem[tx_wp] <= tx_data_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_baud <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 9'h1FF;
            tx_reg  <= 1'b1;
        end else begin
            if (tx_push) tx_wp <= tx_wp + 2'd1;
            if (tx_pop)  tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + {2'b00, tx_push} - {2'b00, tx_pop};

            if (tx_start) begin
                tx_reg  <= 1'b0;
                tx_sh   <= {1'b1, txmem[tx_rp]};
                tx_busy <= 1'b1;
                tx_baud <= 6'd0;
                tx_bit  <= 4'd0;
            end else if (tx_busy) begin
                tx_baud <= tx_baud + 6'd1;
                if (tx_baud == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        tx_reg  <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        tx_reg <= tx_sh[0];
                        tx_sh  <= {1'b1, tx_sh[8:1]};
                    end
                end
            end
        end
    end

    // ---------------- RX FIFO ----------------
    logic [7:0] rxmem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_push;
    logic       rx_pop;
    logic [7:0] rx_byte;

    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];

    always_ff @(posedge clk) begin
        if (rx_push && rx_cnt != 3'd4)
            rxmem[rx_wp] <= rx_byte;
    end

    logic rx_do_push;
    assign rx_do_push = rx_push && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
        end else begin
            if (rx_do_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)     rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_do_push} - {2'b00, rx_pop};
        end
    end

    // ---------------- RX receiver ----------------
    typedef enum logic [1:0] {R_IDLE, R_START, R_DATA, R_STOP} rx_state_t;
    rx_state_t  rx_state;
    logic       rxs;
    logic [5:0] rx_baud;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    assign rx_byte = rx_sh;
    assign rx_push = (rx_state == R_STOP) && (rx_baud == 6'd63);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs      <= 1'b1;
            rx_state <= R_IDLE;
            rx_baud  <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            rxs <= rxd_i;
            case (rx_state)
                R_IDLE: begin
                    rx_baud <= 6'd0;
                    rx_bit  <= 4'd0;
                    if (!rxs) rx_state <= R_START;
                end
                R_START: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd31) begin
                        rx_baud  <= 6'd0;
                        rx_state <= R_DATA;
                    end
                end
                R_DATA: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) begin
                        rx_sh  <= {rxs, rx_sh[7:1]};
                        rx_bit <= rx_bit + 4'd1;
                        if (rx_bit == 4'd7) rx_state <= R_STOP;
                    end
                end
                R_STOP: begin
                    rx_baud <= rx_baud + 6'd1;
                    if (rx_baud == 6'd63) begin
                        rx_state <= R_IDLE;
                    end
                end
                default: rx_state <= R_IDLE;
            endcase
        end
    end

endmodule
