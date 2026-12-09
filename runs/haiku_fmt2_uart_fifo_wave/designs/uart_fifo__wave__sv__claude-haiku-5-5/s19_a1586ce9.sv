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
    tx_state_t       tx_state;
    logic [7:0]      txf_mem [0:3];
    logic [1:0]      txf_wp, txf_rp;
    logic [2:0]      txf_cnt;
    logic [5:0]      tx_cnt;
    logic [3:0]      tx_bit;
    logic [7:0]      tx_sr;
    logic            tx_start;

    assign tx_full_o = (txf_cnt == 3'd4);

    always_comb begin
        tx_start = (tx_state == T_IDLE) && (txf_cnt != 3'd0) && !cts_i;
    end

    // transmit FIFO storage and pointers
    always_ff @(posedge clk) begin
        if (rst) begin
            txf_wp  <= 2'd0;
            txf_rp  <= 2'd0;
            txf_cnt <= 3'd0;
        end else begin
            if (tx_wr_i && (txf_cnt != 3'd4)) begin
                txf_mem[txf_wp] <= tx_data_i;
                txf_wp          <= txf_wp + 2'd1;
            end
            if (tx_start) begin
                txf_rp <= txf_rp + 2'd1;
            end
            case ({(tx_wr_i && (txf_cnt != 3'd4)), tx_start})
                2'b10:   txf_cnt <= txf_cnt + 3'd1;
                2'b01:   txf_cnt <= txf_cnt - 3'd1;
                default: txf_cnt <= txf_cnt;
            endcase
        end
    end

    // transmit frame engine
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= T_IDLE;
            txd_o    <= 1'b1;
            tx_cnt   <= 6'd0;
            tx_bit   <= 4'd0;
            tx_sr    <= 8'd0;
        end else begin
            if (tx_state == T_IDLE) begin
                txd_o <= 1'b1;
                if (tx_start) begin
                    tx_state <= T_RUN;
                    txd_o    <= 1'b0;          // start bit
                    tx_sr    <= txf_mem[txf_rp];
                    tx_cnt   <= 6'd0;
                    tx_bit   <= 4'd0;
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_state <= T_IDLE;   // stop bit finished
                        txd_o    <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit < 4'd8) begin
                            txd_o <= tx_sr[0];
                            tx_sr <= {1'b0, tx_sr[7:1]};
                        end else begin
                            txd_o <= 1'b1;    // stop bit
                        end
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ---------------- Receive side ----------------
    rx_state_t       rx_state;
    logic [5:0]      rx_cnt;
    logic [3:0]      rx_bit;
    logic [7:0]      rx_sh;
    logic [7:0]      rxf_mem [0:3];
    logic [1:0]      rxf_wp, rxf_rp;
    logic [2:0]      rxf_cnt;
    logic            rx_push;
    logic            rx_pop;

    assign rx_empty_o = (rxf_cnt == 3'd0);
    assign rts_o      = (rxf_cnt == 3'd4);
    assign rx_data_o  = rxf_mem[rxf_rp];

    always_comb begin
        rx_push = (rx_state == R_RUN) && (rx_cnt == 6'd32) && (rx_bit == 4'd9)
                  && rxd_i && (rxf_cnt != 3'd4);
        rx_pop  = rx_rd_i && (rxf_cnt != 3'd0);
    end

    // receive FIFO storage and pointers
    always_ff @(posedge clk) begin
        if (rst) begin
            rxf_wp  <= 2'd0;
            rxf_rp  <= 2'd0;
            rxf_cnt <= 3'd0;
        end else begin
            if (rx_push) begin
                rxf_mem[rxf_wp] <= rx_sh;
                rxf_wp          <= rxf_wp + 2'd1;
            end
            if (rx_pop) begin
                rxf_rp <= rxf_rp + 2'd1;
            end
            case ({rx_push, rx_pop})
                2'b10:   rxf_cnt <= rxf_cnt + 3'd1;
                2'b01:   rxf_cnt <= rxf_cnt - 3'd1;
                default: rxf_cnt <= rxf_cnt;
            endcase
        end
    end

    // receive frame engine
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= R_IDLE;
            rx_cnt   <= 6'd0;
            rx_bit   <= 4'd0;
            rx_sh    <= 8'd0;
        end else begin
            if (rx_state == R_IDLE) begin
                if (!rxd_i) begin             // start bit edge
                    rx_state <= R_RUN;
                    rx_cnt   <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
                if (rx_cnt == 6'd63) begin
                    rx_bit <= rx_bit + 4'd1;
                end
                if (rx_cnt == 6'd32) begin
                    if (rx_bit == 4'd0) begin
                        if (rxd_i) rx_state <= R_IDLE;   // false start
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxd_i, rx_sh[7:1]};    // LSB first
                    end else begin
                        rx_state <= R_IDLE;              // stop bit sampled
                    end
                end
            end
        end
    end

endmodule
