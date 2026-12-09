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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_RUN = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_RUN = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    tx_state_t  tx_st;
    logic [5:0] tx_cyc;
    logic [3:0] tx_bit;
    logic [7:0] tx_sh;
    logic       tx_wr, tx_pop;

    always_comb begin
        tx_wr  = tx_wr_i && (tx_cnt != 3'd4);
        tx_pop = (tx_st == T_IDLE) && !cts_i && (tx_cnt != 3'd0);
        tx_full_o = (tx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_st   <= T_IDLE;
            txd_o   <= 1'b1;
            tx_cyc  <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 8'd0;
        end else begin
            if (tx_wr) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            if (tx_wr && !tx_pop)
                tx_cnt <= tx_cnt + 3'd1;
            else if (tx_pop && !tx_wr)
                tx_cnt <= tx_cnt - 3'd1;

            case (tx_st)
                T_IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_pop) begin
                        tx_st  <= T_RUN;
                        txd_o  <= 1'b0;          // start bit
                        tx_cyc <= 6'd0;
                        tx_bit <= 4'd0;
                        tx_sh  <= tx_mem[tx_rp];
                        tx_rp  <= tx_rp + 2'd1;
                    end
                end
                T_RUN: begin
                    if (tx_cyc == 6'd63) begin
                        tx_cyc <= 6'd0;
                        if (tx_bit == 4'd9) begin
                            tx_st <= T_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            if (tx_bit < 4'd8) begin
                                txd_o <= tx_sh[0];
                                tx_sh <= {1'b0, tx_sh[7:1]};
                            end else begin
                                txd_o <= 1'b1;   // stop bit
                            end
                        end
                    end else begin
                        tx_cyc <= tx_cyc + 6'd1;
                    end
                end
                default: tx_st <= T_IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    rx_state_t  rx_st;
    logic [5:0] rx_cyc;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rxd_q;
    logic       rx_push, rx_pop;

    always_comb begin
        rx_push     = (rx_st == R_RUN) && (rx_cyc == 6'd32) && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
        rx_pop      = rx_rd_i && (rx_cnt != 3'd0);
        rx_data_o   = rx_mem[rx_rp];
        rx_empty_o  = (rx_cnt == 3'd0);
        rts_o       = (rx_cnt == 3'd4);
    end

    always_ff @(posedge clk) begin
        rxd_q <= rxd_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_st  <= R_IDLE;
            rx_cyc <= 6'd0;
            rx_bit <= 4'd0;
            rx_sh  <= 8'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            if (rx_push && !rx_pop)
                rx_cnt <= rx_cnt + 3'd1;
            else if (rx_pop && !rx_push)
                rx_cnt <= rx_cnt - 3'd1;

            case (rx_st)
                R_IDLE: begin
                    if (!rxd_q) begin
                        rx_st  <= R_RUN;
                        rx_cyc <= 6'd0;
                        rx_bit <= 4'd0;
                    end
                end
                R_RUN: begin
                    if (rx_cyc == 6'd32) begin
                        if (rx_bit >= 4'd1 && rx_bit <= 4'd8)
                            rx_sh <= {rxd_q, rx_sh[7:1]};
                        if (rx_bit == 4'd9)
                            rx_st <= R_IDLE;
                    end
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= 6'd0;
                        rx_bit <= rx_bit + 4'd1;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                default: rx_st <= R_IDLE;
            endcase
        end
    end

endmodule
