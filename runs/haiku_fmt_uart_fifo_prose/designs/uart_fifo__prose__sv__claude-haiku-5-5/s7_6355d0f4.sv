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

    state_t      tx_state;
    state_t      rx_state;

    // ---------------- Transmit side ----------------
    logic [7:0]  tx_mem [4];
    logic [1:0]  tx_wr_ptr;
    logic [1:0]  tx_rd_ptr;
    logic [2:0]  tx_cnt;
    logic [3:0]  tx_bit;
    logic [5:0]  tx_tmr;
    logic [7:0]  tx_sh;

    logic        tx_pop;
    logic        tx_wr_ok;

    always_comb begin
        tx_full_o = (tx_cnt == 3'd4);
        tx_pop    = (tx_state == S_IDLE) && !cts_i && (tx_cnt != 3'd0);
        tx_wr_ok  = tx_wr_i && (tx_cnt != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state  <= S_IDLE;
            txd_o     <= 1'b1;
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_cnt    <= 3'd0;
            tx_bit    <= 4'd0;
            tx_tmr    <= 6'd0;
            tx_sh     <= 8'd0;
        end else begin
            if (tx_wr_ok) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr         <= tx_wr_ptr + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_wr_ok} - {2'b00, tx_pop};

            if (tx_state == S_IDLE) begin
                txd_o <= 1'b1;
                if (tx_pop) begin
                    tx_state  <= S_BUSY;
                    txd_o     <= 1'b0;          // start bit
                    tx_tmr    <= 6'd0;
                    tx_bit    <= 4'd0;
                    tx_sh     <= tx_mem[tx_rd_ptr];
                    tx_rd_ptr <= tx_rd_ptr + 2'd1;
                end
            end else begin
                tx_tmr <= tx_tmr + 6'd1;
                if (tx_tmr == 6'd63) begin
                    if (tx_bit == 4'd9) begin
                        tx_state <= S_IDLE;
                        txd_o    <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit < 4'd8)
                            txd_o <= tx_sh[tx_bit[2:0]];
                        else
                            txd_o <= 1'b1;     // stop bit
                    end
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0]  rx_mem [4];
    logic [1:0]  rx_wr_ptr;
    logic [1:0]  rx_rd_ptr;
    logic [2:0]  rx_cnt;
    logic [3:0]  rx_bit;
    logic [5:0]  rx_tmr;
    logic [7:0]  rx_sh;
    logic        rx_prev;

    logic        rx_push;
    logic        rx_pop;
    logic        rx_start;

    always_comb begin
        rx_empty_o = (rx_cnt == 3'd0);
        rts_o      = (rx_cnt == 3'd4);
        rx_data_o  = rx_mem[rx_rd_ptr];
        rx_start   = (rx_state == S_IDLE) && rx_prev && !rxd_i;
        rx_push    = (rx_state == S_BUSY) && (rx_tmr == 6'd31) && (rx_bit == 4'd9)
                     && rxd_i && (rx_cnt != 3'd4);
        rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state  <= S_IDLE;
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_cnt    <= 3'd0;
            rx_bit    <= 4'd0;
            rx_tmr    <= 6'd0;
            rx_sh     <= 8'd0;
            rx_prev   <= 1'b1;
        end else begin
            rx_prev <= rxd_i;

            if (rx_push) begin
                rx_mem[rx_wr_ptr] <= rx_sh;
                rx_wr_ptr         <= rx_wr_ptr + 2'd1;
            end
            if (rx_pop)
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (rx_state == S_IDLE) begin
                if (rx_start) begin
                    rx_state <= S_BUSY;
                    rx_tmr   <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_tmr <= rx_tmr + 6'd1;
                if (rx_tmr == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        if (rxd_i)                  // false start
                            rx_state <= S_IDLE;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                    end else begin                  // stop bit sample
                        rx_state <= S_IDLE;
                    end
                end
                if (rx_tmr == 6'd63)
                    rx_bit <= rx_bit + 4'd1;
            end
        end
    end

endmodule
