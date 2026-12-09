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
    // Transmit path
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    tx_state_t tx_st;

    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic [9:0] tx_sr;
    logic [5:0] tx_cyc;
    logic [3:0] tx_nb;

    logic tx_push;
    logic tx_start;

    assign tx_push    = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_start   = (tx_st == T_IDLE) && (tx_cnt != 3'd0) && !cts_i;
    assign tx_full_o  = (tx_cnt == 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st  <= T_IDLE;
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            txd_o  <= 1'b1;
            tx_sr  <= 10'h3FF;
            tx_cyc <= 6'd0;
            tx_nb  <= 4'd0;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end

            if (tx_start) begin
                tx_cnt <= tx_cnt + {2'b0, tx_push} - 3'd1;
            end else begin
                tx_cnt <= tx_cnt + {2'b0, tx_push};
            end

            case (tx_st)
                T_IDLE: begin
                    if (tx_start) begin
                        tx_sr  <= {1'b1, tx_mem[tx_rp], 1'b0};
                        tx_rp  <= tx_rp + 2'd1;
                        txd_o  <= 1'b0;   // start bit
                        tx_cyc <= 6'd0;
                        tx_nb  <= 4'd0;
                        tx_st  <= T_BUSY;
                    end
                end
                T_BUSY: begin
                    if (tx_cyc == 6'd63) begin
                        tx_cyc <= 6'd0;
                        tx_sr  <= {1'b1, tx_sr[9:1]};
                        if (tx_nb == 4'd9) begin
                            tx_st <= T_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tx_nb <= tx_nb + 4'd1;
                            txd_o <= tx_sr[1];
                        end
                    end else begin
                        tx_cyc <= tx_cyc + 6'd1;
                    end
                end
                default: tx_st <= T_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Receive path
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;
    rx_state_t rx_st;

    logic rxs1, rxs;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic [7:0] rx_sr;
    logic [5:0] rx_cyc;
    logic [3:0] rx_nb;

    logic rx_push;
    logic rx_pop;

    assign rx_push   = (rx_st == R_BUSY) && (rx_cyc == 6'd31) && (rx_nb == 4'd9) && (rxs == 1'b1) && (rx_cnt != 3'd4);
    assign rx_pop    = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o     = (rx_cnt == 3'd4);
    assign rx_data_o = rx_mem[rx_rp];

    // Input synchroniser
    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1 <= 1'b1;
            rxs  <= 1'b1;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st  <= R_IDLE;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_sr  <= 8'd0;
            rx_cyc <= 6'd0;
            rx_nb  <= 4'd0;
        end else begin
            // FIFO bookkeeping
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sr;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_cnt <= rx_cnt + {2'b0, rx_push} - {2'b0, rx_pop};

            // Frame reception
            case (rx_st)
                R_IDLE: begin
                    if (!rxs) begin
                        rx_st  <= R_BUSY;
                        rx_cyc <= 6'd0;
                        rx_nb  <= 4'd0;
                    end
                end
                R_BUSY: begin
                    if (rx_cyc == 6'd31) begin
                        if (rx_nb == 4'd0) begin
                            if (rxs) rx_st <= R_IDLE;   // not a real start bit
                        end else if (rx_nb == 4'd9) begin
                            rx_st <= R_IDLE;            // stop bit sampled
                        end else begin
                            rx_sr <= {rxs, rx_sr[7:1]};  // LSB first
                        end
                    end
                    if (rx_cyc == 6'd63) begin
                        rx_cyc <= 6'd0;
                        rx_nb  <= rx_nb + 4'd1;
                    end else begin
                        rx_cyc <= rx_cyc + 6'd1;
                    end
                end
                default: rx_st <= R_IDLE;
            endcase
        end
    end

endmodule
