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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    state_t       tx_st;
    logic [7:0]   tx_mem [4];
    logic [1:0]   tx_wp, tx_rp;
    logic [2:0]   tx_cnt;
    logic [9:0]   tx_frame;
    logic [3:0]   tx_bit;
    logic [5:0]   tx_cyc;
    logic         tx_start;
    logic         tx_push;

    assign tx_start = (tx_st == S_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_push  = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_full_o = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st    <= S_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_bit   <= 4'd0;
            tx_cyc   <= 6'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end

            if (tx_start) begin
                tx_rp    <= tx_rp + 2'd1;
                tx_frame <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_st    <= S_BUSY;
                tx_bit   <= 4'd0;
                tx_cyc   <= 6'd0;
            end else if (tx_st == S_BUSY) begin
                if (tx_cyc == 6'd63) begin
                    tx_cyc <= 6'd0;
                    if (tx_bit == 4'd9)
                        tx_st <= S_IDLE;
                    else
                        tx_bit <= tx_bit + 4'd1;
                end else begin
                    tx_cyc <= tx_cyc + 6'd1;
                end
            end

            tx_cnt <= tx_cnt + {2'b00, tx_push} - {2'b00, tx_start};
        end
    end

    always_comb begin
        if (tx_st == S_BUSY)
            txd_o = tx_frame[tx_bit];
        else
            txd_o = 1'b1;
    end

    // ---------------- Receive side ----------------
    state_t       rx_st;
    logic [7:0]   rx_mem [4];
    logic [1:0]   rx_wp, rx_rp;
    logic [2:0]   rx_cnt;
    logic [7:0]   rx_sh;
    logic [3:0]   rx_bit;
    logic [5:0]   rx_cyc;
    logic         rx_push;
    logic         rx_pop;

    assign rx_push = (rx_st == S_BUSY) && (rx_cyc == 6'd31) && (rx_bit == 4'd9)
                     && rxd_i && (rx_cnt != 3'd4);
    assign rx_pop  = rx_rd_i && (rx_cnt != 3'd0);

    assign rx_data_o  = rx_mem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st  <= S_IDLE;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_sh  <= 8'd0;
            rx_bit <= 4'd0;
            rx_cyc <= 6'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (rx_st == S_IDLE) begin
                if (!rxd_i) begin
                    rx_st  <= S_BUSY;
                    rx_cyc <= 6'd0;
                    rx_bit <= 4'd0;
                end
            end else begin
                rx_cyc <= (rx_cyc == 6'd63) ? 6'd0 : rx_cyc + 6'd1;
                if (rx_cyc == 6'd63)
                    rx_bit <= rx_bit + 4'd1;

                if (rx_cyc == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit check: reject false start
                        if (rxd_i)
                            rx_st <= S_IDLE;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                    end else begin
                        // stop bit sampled; frame complete
                        rx_st <= S_IDLE;
                    end
                end
            end
        end
    end

endmodule
