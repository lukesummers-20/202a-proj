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

    typedef enum logic [0:0] {IDLE = 1'b0, BUSY = 1'b1} st_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    st_t        tx_st;
    logic [5:0] tx_sub;
    logic [3:0] tx_bit;
    logic [9:0] tx_sh;
    logic       tx_start;
    logic       tx_wr_ok;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_wr_ok  = tx_wr_i && !tx_full_o;
    assign tx_start  = (tx_st == IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign txd_o     = (tx_st == BUSY) ? tx_sh[tx_bit] : 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_st  <= IDLE;
            tx_sub <= 6'd0;
            tx_bit <= 4'd0;
            tx_sh  <= 10'h3FF;
        end else begin
            if (tx_wr_ok) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end

            if (tx_start) begin
                tx_sh  <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_rp  <= tx_rp + 2'd1;
                tx_st  <= BUSY;
                tx_sub <= 6'd0;
                tx_bit <= 4'd0;
            end else if (tx_st == BUSY) begin
                if (tx_sub == 6'd63) begin
                    tx_sub <= 6'd0;
                    if (tx_bit == 4'd9)
                        tx_st <= IDLE;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end else begin
                    tx_sub <= tx_sub + 6'd1;
                end
            end

            case ({tx_wr_ok, tx_start})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    st_t        rx_st;
    logic [5:0] rx_sub;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_push    = (rx_st == BUSY) && (rx_sub == 6'd31) && (rx_bit == 4'd9) && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_st  <= IDLE;
            rx_sub <= 6'd0;
            rx_bit <= 4'd0;
            rx_sh  <= 8'd0;
        end else begin
            if (rx_st == IDLE) begin
                if (!rxd_i) begin
                    rx_st  <= BUSY;
                    rx_sub <= 6'd0;
                    rx_bit <= 4'd0;
                end
            end else begin
                if (rx_sub == 6'd31) begin
                    if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                    if (rx_bit == 4'd9)
                        rx_st <= IDLE;
                end
                if (rx_sub == 6'd63) begin
                    rx_sub <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_sub <= rx_sub + 6'd1;
                end
            end

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end

            if (rx_rd_i) begin
                rx_rp <= rx_rp + 2'd1;
            end

            case ({rx_push, rx_rd_i})
                2'b10:   rx_cnt <= rx_cnt + 3'd1;
                2'b01:   rx_cnt <= rx_cnt - 3'd1;
                default: rx_cnt <= rx_cnt;
            endcase
        end
    end

endmodule
