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
    logic [7:0]   txmem [0:3];
    logic [1:0]   tx_wp, tx_rp;
    logic [2:0]   tx_cnt;
    logic [5:0]   tx_cyc;
    logic [3:0]   tx_bit;
    logic [9:0]   tx_sr;
    logic         tx_start;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_start  = (tx_st == S_IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            txmem[tx_wp] <= tx_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st  <= S_IDLE;
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_cyc <= 6'd0;
            tx_bit <= 4'd0;
            tx_sr  <= 10'h3FF;
            txd_o  <= 1'b1;
        end else begin
            tx_cnt <= tx_cnt + {2'b00, tx_wr_i} - {2'b00, tx_start};
            if (tx_wr_i) tx_wp <= tx_wp + 2'd1;
            case (tx_st)
                S_IDLE: begin
                    if (tx_start) begin
                        tx_st  <= S_BUSY;
                        tx_sr  <= {1'b1, txmem[tx_rp], 1'b0};
                        tx_rp  <= tx_rp + 2'd1;
                        tx_cyc <= 6'd0;
                        tx_bit <= 4'd0;
                        txd_o  <= 1'b0;   // start bit begins
                    end
                end
                S_BUSY: begin
                    tx_cyc <= tx_cyc + 6'd1;
                    if (tx_cyc == 6'd63) begin
                        if (tx_bit == 4'd9) begin
                            tx_st <= S_IDLE;
                            txd_o <= 1'b1;
                        end else begin
                            tx_bit <= tx_bit + 4'd1;
                            tx_sr  <= tx_sr >> 1;
                            txd_o  <= tx_sr[1];
                        end
                    end
                end
                default: tx_st <= S_IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    state_t       rx_st;
    logic         rxd_q;
    logic [5:0]   rx_cyc;
    logic [3:0]   rx_bit;
    logic [7:0]   rx_sh;
    logic [7:0]   rxmem [0:3];
    logic [1:0]   rx_wp, rx_rp;
    logic [2:0]   rx_cnt;
    logic         rx_push, rx_pop;

    assign rx_push    = (rx_st == S_BUSY) && (rx_cyc == 6'd31) && (rx_bit == 4'd9) && (rx_cnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];

    always_ff @(posedge clk) begin
        if (rx_push) begin
            rxmem[rx_wp] <= rx_sh;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st  <= S_IDLE;
            rxd_q  <= 1'b1;
            rx_cyc <= 6'd0;
            rx_bit <= 4'd0;
            rx_sh  <= 8'd0;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
        end else begin
            rxd_q  <= rxd_i;
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};
            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_pop)  rx_rp <= rx_rp + 2'd1;

            case (rx_st)
                S_IDLE: begin
                    if (rxd_q && !rxd_i) begin
                        rx_st  <= S_BUSY;
                        rx_cyc <= 6'd0;
                        rx_bit <= 4'd0;
                    end
                end
                S_BUSY: begin
                    rx_cyc <= rx_cyc + 6'd1;
                    if (rx_cyc == 6'd31) begin
                        if (rx_bit == 4'd9) begin
                            rx_st <= S_IDLE;
                        end else begin
                            rx_bit <= rx_bit + 4'd1;
                            if (rx_bit != 4'd0) begin
                                rx_sh <= {rxd_i, rx_sh[7:1]};
                            end
                        end
                    end
                end
                default: rx_st <= S_IDLE;
            endcase
        end
    end

endmodule
