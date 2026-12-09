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

    // ---------------- Transmit side ----------------
    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;

    tx_state_t tx_state;
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;
    logic [7:0] tx_sh;
    logic [5:0] tx_tick;
    logic [3:0] tx_bitn;
    logic       tx_push, tx_pop;

    always_comb begin
        tx_push = tx_wr_i && (tx_count != 3'd4);
        tx_pop  = (tx_state == T_IDLE) && (tx_count != 3'd0) && !cts_i;
        tx_full_o = (tx_count == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= T_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_count <= 3'd0;
            tx_sh    <= 8'd0;
            tx_tick  <= 6'd0;
            tx_bitn  <= 4'd0;
            txd_o    <= 1'b1;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            tx_count <= tx_count + {2'b00, tx_push} - {2'b00, tx_pop};

            if (tx_pop) begin
                tx_rp    <= tx_rp + 2'd1;
                tx_sh    <= tx_mem[tx_rp];
                tx_state <= T_BUSY;
                tx_bitn  <= 4'd0;
                tx_tick  <= 6'd0;
                txd_o    <= 1'b0;   // start bit
            end else if (tx_state == T_BUSY) begin
                if (tx_tick == 6'd63) begin
                    tx_tick <= 6'd0;
                    tx_bitn <= tx_bitn + 4'd1;
                    if (tx_bitn == 4'd9) begin
                        tx_state <= T_IDLE;
                        txd_o    <= 1'b1;
                    end else if (tx_bitn < 4'd8) begin
                        txd_o <= tx_sh[0];
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end else begin
                        txd_o <= 1'b1;     // stop bit
                    end
                end else begin
                    tx_tick <= tx_tick + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    rx_state_t rx_state;
    logic       rxd_q;
    logic [7:0] rx_sh;
    logic [5:0] rx_tick;
    logic [3:0] rx_bitn;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    logic       rx_push, rx_pop;

    always_comb begin
        rx_push = (rx_state == R_BUSY) && (rx_tick == 6'd31) &&
                  (rx_bitn == 4'd9) && rxd_i && (rx_count != 3'd4);
        rx_pop  = rx_rd_i && (rx_count != 3'd0);
        rx_empty_o = (rx_count == 3'd0);
        rts_o      = (rx_count == 3'd4);
        rx_data_o  = rx_mem[rx_rp];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= R_IDLE;
            rxd_q    <= 1'b1;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
            rx_sh    <= 8'd0;
            rx_tick  <= 6'd0;
            rx_bitn  <= 4'd0;
        end else begin
            rxd_q <= rxd_i;

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_count <= rx_count + {2'b00, rx_push} - {2'b00, rx_pop};

            if (rx_state == R_IDLE) begin
                if (rxd_q && !rxd_i) begin
                    rx_state <= R_BUSY;
                    rx_tick  <= 6'd0;
                    rx_bitn  <= 4'd0;
                end
            end else begin
                if (rx_tick == 6'd63) begin
                    rx_tick <= 6'd0;
                    rx_bitn <= rx_bitn + 4'd1;
                end else begin
                    rx_tick <= rx_tick + 6'd1;
                end

                if (rx_tick == 6'd31) begin
                    if (rx_bitn == 4'd0) begin
                        // false start bit check
                        if (rxd_i) rx_state <= R_IDLE;
                    end else if (rx_bitn <= 4'd8) begin
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                    end else begin
                        // stop bit sampled; byte pushed via rx_push if valid
                        rx_state <= R_IDLE;
                    end
                end
            end
        end
    end

endmodule
