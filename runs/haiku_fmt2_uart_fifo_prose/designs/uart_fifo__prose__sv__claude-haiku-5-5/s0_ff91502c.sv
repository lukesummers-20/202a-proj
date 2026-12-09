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

    typedef enum logic [0:0] {T_IDLE, T_BUSY} tx_state_t;
    typedef enum logic [0:0] {R_IDLE, R_BUSY} rx_state_t;

    tx_state_t tx_state;
    rx_state_t rx_state;

    // ---------------- Transmit FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;
    logic       tx_push;
    logic       tx_pop;

    // ---------------- Transmitter datapath ----------------
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    // ---------------- Receive FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;
    logic       rx_push;
    logic       rx_pop;

    // ---------------- Receiver datapath ----------------
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;

    // Combinational control
    always_comb begin
        tx_full_o = (tx_count == 3'd4);
        tx_push   = tx_wr_i && (tx_count != 3'd4);
        tx_pop    = (tx_state == T_IDLE) && !cts_i && (tx_count != 3'd0);

        rx_empty_o = (rx_count == 3'd0);
        rts_o      = (rx_count == 3'd4);
        rx_data_o  = rx_mem[rx_rd_ptr];
        rx_pop     = rx_rd_i && (rx_count != 3'd0);

        rx_push = (rx_state == R_BUSY) && (rx_cnt == 6'd31) && (rx_bit == 4'd9)
                  && rxd_i && (rx_count != 3'd4);
    end

    // Transmit FIFO memory (no reset needed)
    always_ff @(posedge clk) begin
        if (tx_push) begin
            tx_mem[tx_wr_ptr] <= tx_data_i;
        end
    end

    // Transmit FIFO control
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
        end else begin
            if (tx_push) tx_wr_ptr <= tx_wr_ptr + 2'd1;
            if (tx_pop)  tx_rd_ptr <= tx_rd_ptr + 2'd1;
            tx_count <= tx_count + {2'b00, tx_push} - {2'b00, tx_pop};
        end
    end

    // Transmitter
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= T_IDLE;
            txd_o    <= 1'b1;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sh    <= 8'd0;
        end else begin
            case (tx_state)
                T_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_state <= T_BUSY;
                        txd_o    <= 1'b0;          // start bit
                        tx_sh    <= tx_mem[tx_rd_ptr];
                        tx_cnt   <= 6'd0;
                        tx_bit   <= 4'd0;
                    end
                end
                T_BUSY: begin
                    if (tx_cnt == 6'd63) begin
                        tx_cnt <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_state <= T_IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            if (tx_bit < 4'd8) begin
                                txd_o <= tx_sh[0];
                                tx_sh <= {1'b0, tx_sh[7:1]};
                            end else begin
                                txd_o <= 1'b1;     // stop bit
                            end
                        end
                    end else begin
                        tx_cnt <= tx_cnt + 6'd1;
                    end
                end
                default: begin
                    tx_state <= T_IDLE;
                end
            endcase
        end
    end

    // Receive FIFO memory (no reset needed)
    always_ff @(posedge clk) begin
        if (rx_push) begin
            rx_mem[rx_wr_ptr] <= rx_sh;
        end
    end

    // Receive FIFO control
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
        end else begin
            if (rx_push) rx_wr_ptr <= rx_wr_ptr + 2'd1;
            if (rx_pop)  rx_rd_ptr <= rx_rd_ptr + 2'd1;
            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, rx_pop};
        end
    end

    // Receiver
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= R_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            case (rx_state)
                R_IDLE: begin
                    if (!rxd_i) begin
                        rx_state <= R_BUSY;
                        rx_cnt   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                R_BUSY: begin
                    if (rx_cnt == 6'd63) begin
                        rx_cnt <= 6'd0;
                        rx_bit <= rx_bit + 4'd1;
                    end else begin
                        rx_cnt <= rx_cnt + 6'd1;
                    end

                    if (rx_cnt == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            // start bit centre: abort on false start
                            if (rxd_i) rx_state <= R_IDLE;
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh <= {rxd_i, rx_sh[7:1]};
                        end else begin
                            // stop bit centre: frame complete
                            rx_state <= R_IDLE;
                        end
                    end
                end
                default: begin
                    rx_state <= R_IDLE;
                end
            endcase
        end
    end

endmodule
