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
    state_t       tx_state;
    logic [7:0]   tx_mem [4];
    logic [1:0]   tx_wp, tx_rp;
    logic [2:0]   tx_cnt;
    logic [5:0]   tx_tick;
    logic [3:0]   tx_idx;
    logic [7:0]   tx_sh;
    logic         tx_push, tx_pop;

    always_comb begin
        tx_push = tx_wr_i && (tx_cnt != 3'd4);
        tx_pop  = (tx_state == IDLE) && !cts_i && (tx_cnt != 3'd0);
        tx_full_o = (tx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= IDLE;
            txd_o    <= 1'b1;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_tick  <= 6'd0;
            tx_idx   <= 4'd0;
            tx_sh    <= 8'd0;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            tx_cnt <= tx_cnt + {2'b0, tx_push} - {2'b0, tx_pop};

            case (tx_state)
                IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_state <= BUSY;
                        tx_sh    <= tx_mem[tx_rp];
                        tx_rp    <= tx_rp + 2'd1;
                        tx_idx   <= 4'd0;
                        tx_tick  <= 6'd0;
                        txd_o    <= 1'b0;   // start bit
                    end
                end
                BUSY: begin
                    if (tx_tick == 6'd63) begin
                        tx_tick <= 6'd0;
                        if (tx_idx == 4'd9) begin
                            tx_state <= IDLE;
                            txd_o    <= 1'b1;
                        end else begin
                            tx_idx <= tx_idx + 4'd1;
                            if (tx_idx == 4'd8)
                                txd_o <= 1'b1;             // stop bit
                            else
                                txd_o <= tx_sh[tx_idx[2:0]];
                        end
                    end else begin
                        tx_tick <= tx_tick + 6'd1;
                    end
                end
                default: tx_state <= IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic         rxd_s1, rxd_s2;
    state_t       rx_state;
    logic [7:0]   rx_mem [4];
    logic [1:0]   rx_wp, rx_rp;
    logic [2:0]   rx_cnt;
    logic [5:0]   rx_tick;
    logic [3:0]   rx_idx;
    logic [7:0]   rx_sh;
    logic         rx_push, rx_pop;
    logic         rx_stop_samp;

    always_comb begin
        rx_stop_samp = (rx_state == BUSY) && (rx_idx == 4'd9) && (rx_tick == 6'd31);
        rx_push      = rx_stop_samp && (rx_cnt != 3'd4);
        rx_pop       = rx_rd_i && (rx_cnt != 3'd0);
        rx_empty_o   = (rx_cnt == 3'd0);
        rts_o        = (rx_cnt == 3'd4);
        rx_data_o    = rx_mem[rx_rp];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1   <= 1'b1;
            rxd_s2   <= 1'b1;
            rx_state <= IDLE;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_tick  <= 6'd0;
            rx_idx   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b0, rx_push} - {2'b0, rx_pop};

            case (rx_state)
                IDLE: begin
                    if (!rxd_s2) begin
                        rx_state <= BUSY;
                        rx_idx   <= 4'd0;
                        rx_tick  <= 6'd0;
                    end
                end
                BUSY: begin
                    // sample data bits at mid-bit (idx 1..8), LSB first
                    if (rx_tick == 6'd31 && rx_idx != 4'd0 && rx_idx != 4'd9)
                        rx_sh <= {rxd_s2, rx_sh[7:1]};

                    if (rx_tick == 6'd31 && rx_idx == 4'd9) begin
                        rx_state <= IDLE;   // stop bit sampled, frame done
                    end else if (rx_tick == 6'd63) begin
                        rx_tick <= 6'd0;
                        rx_idx  <= rx_idx + 4'd1;
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end
                end
                default: rx_state <= IDLE;
            endcase
        end
    end

endmodule
