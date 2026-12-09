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

    typedef enum logic {T_IDLE, T_BUSY} tx_st_t;
    typedef enum logic {R_IDLE, R_BUSY} rx_st_t;

    tx_st_t tx_st;
    rx_st_t rx_st;

    // transmit FIFO
    logic [7:0] txmem [4];
    logic [1:0] txwr, txrd;
    logic [2:0] txcnt;

    // receive FIFO
    logic [7:0] rxmem [4];
    logic [1:0] rxwr, rxrd;
    logic [2:0] rxcnt;

    // transmitter datapath
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;

    // receiver datapath
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rxd_s1, rxd_s2;

    logic tx_wr_ok, tx_pop, tx_start;
    logic rx_push, rx_pop;

    always_comb begin
        tx_wr_ok = tx_wr_i && (txcnt != 3'd4);
        tx_start = (tx_st == T_IDLE) && !cts_i && (txcnt != 3'd0);
        tx_pop   = tx_start;
        rx_pop   = rx_rd_i && (rxcnt != 3'd0);
        rx_push  = (rx_st == R_BUSY) && (rx_cnt == 6'd31) && (rx_bit == 4'd9) && (rxcnt != 3'd4);
    end

    assign tx_full_o  = (txcnt == 3'd4);
    assign rts_o      = (rxcnt == 3'd4);
    assign rx_empty_o = (rxcnt == 3'd0);
    assign rx_data_o  = rxmem[rxrd];

    // ---------------- transmitter ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st   <= T_IDLE;
            txd_o   <= 1'b1;
            tx_cnt  <= '0;
            tx_bit  <= '0;
            tx_sh   <= '0;
            txwr    <= '0;
            txrd    <= '0;
            txcnt   <= '0;
        end else begin
            if (tx_wr_ok) begin
                txmem[txwr] <= tx_data_i;
                txwr        <= txwr + 2'd1;
            end
            txcnt <= txcnt + {2'b00, tx_wr_ok} - {2'b00, tx_pop};

            if (tx_st == T_IDLE) begin
                if (tx_start) begin
                    tx_st  <= T_BUSY;
                    txd_o  <= 1'b0;
                    tx_cnt <= '0;
                    tx_bit <= '0;
                    tx_sh  <= txmem[txrd];
                    txrd   <= txrd + 2'd1;
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= '0;
                    if (tx_bit == 4'd9) begin
                        tx_st <= T_IDLE;
                        txd_o <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit == 4'd8) begin
                            txd_o <= 1'b1;          // stop bit
                        end else begin
                            txd_o <= tx_sh[0];      // data bit
                            tx_sh <= tx_sh >> 1;
                        end
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ---------------- receiver ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s2 <= 1'b1;
            rx_st  <= R_IDLE;
            rx_cnt <= '0;
            rx_bit <= '0;
            rx_sh  <= '0;
            rxwr   <= '0;
            rxrd   <= '0;
            rxcnt  <= '0;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;

            if (rx_push) begin
                rxmem[rxwr] <= rx_sh;
                rxwr        <= rxwr + 2'd1;
            end
            if (rx_pop) begin
                rxrd <= rxrd + 2'd1;
            end
            rxcnt <= rxcnt + {2'b00, rx_push} - {2'b00, rx_pop};

            if (rx_st == R_IDLE) begin
                if (!rxd_s2) begin
                    rx_st  <= R_BUSY;
                    rx_cnt <= '0;
                    rx_bit <= '0;
                end
            end else begin
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= '0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end

                if (rx_cnt == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit check: abort if line went high
                        if (rxd_s2) rx_st <= R_IDLE;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_s2, rx_sh[7:1]};
                    end else begin
                        // stop bit sample: frame complete
                        rx_st <= R_IDLE;
                    end
                end
            end
        end
    end

endmodule
