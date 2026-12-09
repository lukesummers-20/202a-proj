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

    typedef enum logic [0:0] {IDLE = 1'b0, BUSY = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] txm [0:3];
    logic [1:0] tx_rp, tx_wp;
    logic [2:0] tx_cnt;
    logic       push_tx, pop_tx;
    state_t     tx_st;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       txd_r;

    assign push_tx = tx_wr_i && (tx_cnt != 3'd4);
    assign pop_tx  = (tx_st == IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_full_o = (tx_cnt == 3'd4);
    assign txd_o = txd_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_rp   <= 2'd0;
            tx_wp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_st   <= IDLE;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
            txd_r   <= 1'b1;
        end else begin
            if (push_tx) begin
                txm[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (pop_tx) begin
                tx_rp <= tx_rp + 2'd1;
            end
            if (push_tx && !pop_tx)
                tx_cnt <= tx_cnt + 3'd1;
            else if (!push_tx && pop_tx)
                tx_cnt <= tx_cnt - 3'd1;

            if (tx_st == IDLE) begin
                if (pop_tx) begin
                    tx_st   <= BUSY;
                    tx_sh   <= txm[tx_rp];
                    txd_r   <= 1'b0;
                    tx_tick <= 6'd0;
                    tx_bit  <= 4'd0;
                end
            end else begin
                if (tx_tick == 6'd63) begin
                    tx_tick <= 6'd0;
                    tx_bit  <= tx_bit + 4'd1;
                    if (tx_bit < 4'd8) begin
                        txd_r <= tx_sh[0];
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end else if (tx_bit == 4'd8) begin
                        txd_r <= 1'b1;          // stop bit
                    end else begin
                        tx_st <= IDLE;          // stop bit complete
                    end
                end else begin
                    tx_tick <= tx_tick + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rxm [0:3];
    logic [1:0] rx_rp, rx_wp;
    logic [2:0] rx_cnt;
    logic       rx_push, rx_pop;
    logic       rx_prev;
    logic       rx_start, rx_samp;
    state_t     rx_st;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    assign rx_start = (rx_st == IDLE) && rx_prev && !rxd_i;
    assign rx_samp  = (rx_st == BUSY) && (rx_tick == 6'd32);
    assign rx_push  = rx_samp && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
    assign rx_pop   = rx_rd_i && (rx_cnt != 3'd0);

    assign rx_data_o  = rxm[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rp   <= 2'd0;
            rx_wp   <= 2'd0;
            rx_cnt  <= 3'd0;
            rx_prev <= 1'b1;
            rx_st   <= IDLE;
            rx_tick <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            rx_prev <= rxd_i;

            if (rx_push) begin
                rxm[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (!rx_push && rx_pop)
                rx_cnt <= rx_cnt - 3'd1;

            if (rx_st == IDLE) begin
                if (rx_start) begin
                    rx_st   <= BUSY;
                    rx_tick <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_samp && rx_bit >= 4'd1 && rx_bit <= 4'd8)
                    rx_sh <= {rxd_i, rx_sh[7:1]};

                if (rx_bit == 4'd9 && rx_tick == 6'd32) begin
                    rx_st <= IDLE;              // stop bit sampled, frame done
                end

                if (rx_tick == 6'd63) begin
                    rx_tick <= 6'd0;
                    rx_bit  <= rx_bit + 4'd1;
                end else begin
                    rx_tick <= rx_tick + 6'd1;
                end
            end
        end
    end

endmodule
