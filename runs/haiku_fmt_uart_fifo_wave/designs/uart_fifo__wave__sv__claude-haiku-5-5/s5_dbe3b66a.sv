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

    // ---------------- Transmit FIFO ----------------
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_cnt;

    // ---------------- Transmitter ----------------
    state_t     tx_state;
    logic [6:0] tx_tick;     // clk cycles within current bit (0..63)
    logic [3:0] tx_bitn;     // bit boundaries passed
    logic [9:0] tx_sh;       // {stop, data, start} shift register
    logic       tx_start;

    assign tx_start = (tx_state == IDLE) && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_state <= IDLE;
            tx_tick  <= '0;
            tx_bitn  <= '0;
            tx_sh    <= 10'h3FF;
            txd_o    <= 1'b1;
        end else begin
            // FIFO write / read
            if (tx_wr_i && (tx_cnt != 3'd4)) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_start)
                tx_rp <= tx_rp + 2'd1;
            tx_cnt <= tx_cnt + ((tx_wr_i && (tx_cnt != 3'd4)) ? 3'd1 : 3'd0)
                             - (tx_start ? 3'd1 : 3'd0);

            // transmitter FSM
            case (tx_state)
                IDLE: begin
                    txd_o <= 1'b1;
                    if (tx_start) begin
                        tx_sh    <= {1'b1, tx_mem[tx_rp], 1'b0};
                        txd_o    <= 1'b0;
                        tx_tick  <= '0;
                        tx_bitn  <= '0;
                        tx_state <= BUSY;
                    end
                end
                BUSY: begin
                    if (tx_tick == 7'd63) begin
                        tx_tick <= '0;
                        if (tx_bitn == 4'd9) begin
                            txd_o    <= 1'b1;
                            tx_state <= IDLE;
                        end else begin
                            txd_o   <= tx_sh[1];
                            tx_sh   <= {1'b1, tx_sh[9:1]};
                            tx_bitn <= tx_bitn + 4'd1;
                        end
                    end else begin
                        tx_tick <= tx_tick + 7'd1;
                    end
                end
                default: tx_state <= IDLE;
            endcase
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    // ---------------- Receive FIFO ----------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_cnt;

    // ---------------- Receiver ----------------
    state_t     rx_state;
    logic [6:0] rx_tick;
    logic [3:0] rx_bitn;
    logic [7:0] rx_sh;
    logic       rxd_prev;
    logic       rx_push;

    logic       rx_thresh;
    assign rx_thresh = (rx_bitn == 4'd0) ? (rx_tick == 7'd31) : (rx_tick == 7'd63);

    always_comb begin
        rx_push = 1'b0;
        if (rx_state == BUSY && rx_thresh && rx_bitn == 4'd9 && rx_cnt != 3'd4)
            rx_push = 1'b1;
    end

    logic rx_pop;
    assign rx_pop = rx_rd_i && (rx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
            rx_state <= IDLE;
            rx_tick  <= '0;
            rx_bitn  <= '0;
            rx_sh    <= '0;
            rxd_prev <= 1'b1;
        end else begin
            rxd_prev <= rxd_i;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;
            rx_cnt <= rx_cnt + (rx_push ? 3'd1 : 3'd0) - (rx_pop ? 3'd1 : 3'd0);

            case (rx_state)
                IDLE: begin
                    if (rxd_prev && !rxd_i) begin
                        rx_state <= BUSY;
                        rx_tick  <= '0;
                        rx_bitn  <= '0;
                    end
                end
                BUSY: begin
                    if (rx_thresh) begin
                        rx_tick <= '0;
                        rx_bitn <= rx_bitn + 4'd1;
                        if (rx_bitn == 4'd0) begin
                            // start bit sample: abort if not a real start
                            if (rxd_i)
                                rx_state <= IDLE;
                        end else if (rx_bitn <= 4'd8) begin
                            rx_sh <= {rxd_i, rx_sh[7:1]};
                        end else begin
                            // stop bit sample: frame complete
                            rx_state <= IDLE;
                        end
                    end else begin
                        rx_tick <= rx_tick + 7'd1;
                    end
                end
                default: rx_state <= IDLE;
            endcase
        end
    end

    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_empty_o = (rx_cnt == 3'd0);

    always_comb begin
        rx_data_o = rx_mem[rx_rp];
    end

endmodule
