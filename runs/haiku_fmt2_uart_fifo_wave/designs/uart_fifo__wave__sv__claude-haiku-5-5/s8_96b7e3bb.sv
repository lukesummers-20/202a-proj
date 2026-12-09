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

    typedef enum logic [0:0] {IDLE = 1'b0, ACTIVE = 1'b1} state_t;

    // ---------------- Transmit side ----------------
    state_t     tx_st;
    logic [7:0] txmem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;
    logic [5:0] tx_cc;
    logic [3:0] tx_bc;
    logic [7:0] tx_sh;
    logic       tx_push, tx_pop;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_push   = tx_wr_i && (tx_cnt != 3'd4);
    assign tx_pop    = (tx_st == IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st  <= IDLE;
            txd_o  <= 1'b1;
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_cc  <= 6'd0;
            tx_bc  <= 4'd0;
            tx_sh  <= 8'd0;
        end else begin
            if (tx_push) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp        <= tx_wp + 2'd1;
            end
            if (tx_pop)
                tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + {2'b00, tx_push} - {2'b00, tx_pop};

            case (tx_st)
                IDLE: begin
                    if (tx_pop) begin
                        tx_st <= ACTIVE;
                        txd_o <= 1'b0;          // start bit
                        tx_cc <= 6'd0;
                        tx_bc <= 4'd0;
                        tx_sh <= txmem[tx_rp];
                    end
                end
                ACTIVE: begin
                    tx_cc <= tx_cc + 6'd1;
                    if (tx_cc == 6'd63) begin
                        tx_bc <= tx_bc + 4'd1;
                        if (tx_bc < 4'd8) begin
                            txd_o <= tx_sh[0];          // data bits LSB first
                            tx_sh <= {1'b0, tx_sh[7:1]};
                        end else if (tx_bc == 4'd8) begin
                            txd_o <= 1'b1;              // stop bit
                        end else begin
                            tx_st <= IDLE;              // stop bit finished
                        end
                    end
                end
                default: tx_st <= IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    state_t     rx_st;
    logic [7:0] rxmem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;
    logic [5:0] rx_cc;
    logic [3:0] rx_bc;
    logic [7:0] rx_sh;
    logic       rx_push, rx_pop;

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rxmem[rx_rp];
    assign rx_push    = (rx_st == ACTIVE) && (rx_cc == 6'd31) && (rx_bc == 4'd9) && (rx_cnt != 3'd4);
    assign rx_pop     = rx_rd_i && (rx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_st  <= IDLE;
            rx_wp  <= 2'd0;
            rx_rp  <= 2'd0;
            rx_cnt <= 3'd0;
            rx_cc  <= 6'd0;
            rx_bc  <= 4'd0;
            rx_sh  <= 8'd0;
        end else begin
            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp        <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_pop};

            case (rx_st)
                IDLE: begin
                    if (!rxd_i) begin
                        rx_st <= ACTIVE;
                        rx_cc <= 6'd0;
                        rx_bc <= 4'd0;
                    end
                end
                ACTIVE: begin
                    rx_cc <= rx_cc + 6'd1;
                    if (rx_cc == 6'd31) begin
                        if (rx_bc == 4'd9) begin
                            rx_st <= IDLE;              // stop bit sampled, byte pushed
                        end else begin
                            rx_bc <= rx_bc + 4'd1;
                            if (rx_bc >= 4'd1 && rx_bc <= 4'd8)
                                rx_sh <= {rxd_i, rx_sh[7:1]};
                        end
                    end
                end
                default: rx_st <= IDLE;
            endcase
        end
    end

endmodule
