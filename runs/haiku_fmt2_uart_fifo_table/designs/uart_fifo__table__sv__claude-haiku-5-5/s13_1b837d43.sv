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

    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {TX_IDLE, TX_ACTIVE} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE, RX_ACTIVE} rx_state_t;

    // ------------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------------
    tx_state_t       tx_state;
    logic [7:0]      txf_mem [4];
    logic [1:0]      txf_wr;
    logic [1:0]      txf_rd;
    logic [2:0]      txf_cnt;
    logic [9:0]      tx_shift;   // index 0 = start bit, 9 = stop bit
    logic [3:0]      tx_bit;
    logic [5:0]      tx_cyc;
    logic            tx_push;
    logic            tx_pop;

    always_comb begin
        tx_push = tx_wr_i && (txf_cnt != 3'd4);
        tx_pop  = (tx_state == TX_IDLE) && !cts_i && (txf_cnt != 3'd0);
    end

    always_comb begin
        tx_full_o = (txf_cnt == 3'd4);
        if (tx_state == TX_ACTIVE)
            txd_o = tx_shift[tx_bit];
        else
            txd_o = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            txf_wr   <= 2'd0;
            txf_rd   <= 2'd0;
            txf_cnt  <= 3'd0;
            tx_shift <= 10'h3FF;
            tx_bit   <= 4'd0;
            tx_cyc   <= 6'd0;
        end else begin
            if (tx_push) begin
                txf_mem[txf_wr] <= tx_data_i;
                txf_wr          <= txf_wr + 2'd1;
            end

            txf_cnt <= txf_cnt + {2'b00, tx_push} - {2'b00, tx_pop};

            case (tx_state)
                TX_IDLE: begin
                    if (tx_pop) begin
                        tx_state <= TX_ACTIVE;
                        tx_shift <= {1'b1, txf_mem[txf_rd], 1'b0};
                        tx_bit   <= 4'd0;
                        tx_cyc   <= 6'd0;
                        txf_rd   <= txf_rd + 2'd1;
                    end
                end
                TX_ACTIVE: begin
                    if (tx_cyc == 6'd63) begin
                        tx_cyc <= 6'd0;
                        if (tx_bit == 4'd9)
                            tx_state <= TX_IDLE;
                        else
                            tx_bit <= tx_bit + 4'd1;
                    end else begin
                        tx_cyc <= tx_cyc + 6'd1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic            rxs_meta;
    logic            rxs_q;
    rx_state_t       rx_state;
    logic [5:0]      rx_cyc;
    logic [3:0]      rx_bit;
    logic [7:0]      rx_sh;
    logic [7:0]      rxf_mem [4];
    logic [1:0]      rxf_wr;
    logic [1:0]      rxf_rd;
    logic [2:0]      rxf_cnt;
    logic            rx_push;

    always_comb begin
        rx_push = (rx_state == RX_ACTIVE) && (rx_cyc == 6'd31) &&
                  (rx_bit == 4'd9) && (rxf_cnt != 3'd4);
        rx_empty_o = (rxf_cnt == 3'd0);
        rts_o      = (rxf_cnt == 3'd4);
        rx_data_o  = rxf_mem[rxf_rd];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs_meta <= 1'b1;
            rxs_q    <= 1'b1;
        end else begin
            rxs_meta <= rxd_i;
            rxs_q    <= rxs_meta;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_cyc   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
            rxf_wr   <= 2'd0;
            rxf_rd   <= 2'd0;
            rxf_cnt  <= 3'd0;
        end else begin
            if (rx_push) begin
                rxf_mem[rxf_wr] <= rx_sh;
                rxf_wr          <= rxf_wr + 2'd1;
            end
            if (rx_rd_i && (rxf_cnt != 3'd0))
                rxf_rd <= rxf_rd + 2'd1;

            rxf_cnt <= rxf_cnt + {2'b00, rx_push} - {2'b00, (rx_rd_i && (rxf_cnt != 3'd0))};

            case (rx_state)
                RX_IDLE: begin
                    if (!rxs_q) begin
                        rx_state <= RX_ACTIVE;
                        rx_cyc   <= 6'd0;
                        rx_bit   <= 4'd0;
                    end
                end
                RX_ACTIVE: begin
                    if (rx_cyc == 6'd31) begin
                        if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                            rx_sh <= {rxs_q, rx_sh[7:1]};
                    end
                    if (rx_cyc == 6'd31 && rx_bit == 4'd9) begin
                        // stop bit sampled: frame complete
                        rx_state <= RX_IDLE;
                    end
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= 6'd0;
                        rx_bit <= rx_bit + 4'd1;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
