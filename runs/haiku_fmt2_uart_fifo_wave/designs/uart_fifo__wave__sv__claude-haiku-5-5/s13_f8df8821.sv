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

    typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;
    logic       tx_push, tx_pop;
    logic       tx_start;
    logic [7:0] tx_sh;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    tx_state_t  tx_st;

    assign tx_full_o = (tx_count == 3'd4);

    always_comb begin
        tx_push  = tx_wr_i && (tx_count != 3'd4);
        tx_start = (tx_st == TX_IDLE) && !cts_i && (tx_count != 3'd0);
        tx_pop   = tx_start;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= '0;
            tx_rp    <= '0;
            tx_count <= '0;
            tx_st    <= TX_IDLE;
            txd_o    <= 1'b1;
            tx_cnt   <= '0;
            tx_bit   <= '0;
            tx_sh    <= '0;
        end else begin
            // FIFO write
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            // FIFO count
            if (tx_push && !tx_pop)
                tx_count <= tx_count + 3'd1;
            else if (tx_pop && !tx_push)
                tx_count <= tx_count - 3'd1;

            // Transmit state machine
            case (tx_st)
                TX_IDLE: begin
                    if (tx_start) begin
                        tx_sh  <= tx_mem[tx_rp];
                        tx_rp  <= tx_rp + 2'd1;
                        txd_o  <= 1'b0;          // start bit
                        tx_st  <= TX_BUSY;
                        tx_cnt <= '0;
                        tx_bit <= '0;
                    end
                end
                TX_BUSY: begin
                    tx_cnt <= tx_cnt + 6'd1;
                    if (tx_cnt == 6'd63) begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8) begin
                            txd_o <= 1'b1;       // stop bit
                        end else if (tx_bit == 4'd9) begin
                            tx_st <= TX_IDLE;    // stop bit finished
                        end else begin
                            txd_o <= tx_sh[tx_bit];
                        end
                    end
                end
                default: tx_st <= TX_IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic       rxd_s1, rxd_s2;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    logic       rx_push, rx_pop;
    logic [7:0] rx_sh;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    rx_state_t  rx_st;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_comb begin
        rx_pop  = rx_rd_i && (rx_count != 3'd0);
        rx_push = 1'b0;
        if (rx_st == RX_BUSY && rx_cnt == 6'd31 && rx_bit == 4'd9)
            rx_push = rxd_s2 && (rx_count != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1   <= 1'b1;
            rxd_s2   <= 1'b1;
            rx_wp    <= '0;
            rx_rp    <= '0;
            rx_count <= '0;
            rx_st    <= RX_IDLE;
            rx_cnt   <= '0;
            rx_bit   <= '0;
            rx_sh    <= '0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            // FIFO write
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            // FIFO read
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            // FIFO count
            if (rx_push && !rx_pop)
                rx_count <= rx_count + 3'd1;
            else if (rx_pop && !rx_push)
                rx_count <= rx_count - 3'd1;

            // Receive state machine
            case (rx_st)
                RX_IDLE: begin
                    if (!rxd_s2) begin       // start bit edge
                        rx_st  <= RX_BUSY;
                        rx_cnt <= '0;
                        rx_bit <= '0;
                    end
                end
                RX_BUSY: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        if (rx_bit == 4'd0) begin
                            if (rxd_s2) rx_st <= RX_IDLE;   // false start
                        end else if (rx_bit <= 4'd8) begin
                            rx_sh <= {rxd_s2, rx_sh[7:1]};
                        end else begin
                            // stop bit sampled; byte pushed via rx_push
                            rx_st <= RX_IDLE;
                        end
                    end else if (rx_cnt == 6'd63) begin
                        rx_bit <= rx_bit + 4'd1;
                    end
                end
                default: rx_st <= RX_IDLE;
            endcase
        end
    end

endmodule
