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

    typedef enum logic [0:0] {TX_IDLE = 1'b0, TX_SEND = 1'b1} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE = 1'b0, RX_BUSY = 1'b1} rx_state_t;

    // ---------------- Transmit side ----------------
    tx_state_t       tx_state;
    logic [7:0]      tx_mem [0:3];
    logic [1:0]      tx_wptr;
    logic [1:0]      tx_rptr;
    logic [2:0]      tx_count;
    logic [7:0]      tx_shreg;
    logic [5:0]      tx_cnt;
    logic [3:0]      tx_bitidx;
    logic            tx_push;
    logic            tx_start;

    assign tx_full_o = (tx_count == 3'd4);
    assign tx_push   = tx_wr_i && !tx_full_o;
    assign tx_start  = (tx_state == TX_IDLE) && !cts_i && (tx_count != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state  <= TX_IDLE;
            tx_wptr   <= 2'd0;
            tx_rptr   <= 2'd0;
            tx_count  <= 3'd0;
            tx_shreg  <= 8'd0;
            tx_cnt    <= 6'd0;
            tx_bitidx <= 4'd0;
            txd_o     <= 1'b1;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wptr] <= tx_data_i;
                tx_wptr         <= tx_wptr + 2'd1;
            end

            if (tx_start) begin
                tx_rptr   <= tx_rptr + 2'd1;
                tx_shreg  <= tx_mem[tx_rptr];
                tx_state  <= TX_SEND;
                tx_cnt    <= 6'd0;
                tx_bitidx <= 4'd0;
                txd_o     <= 1'b0;         // start bit
            end else if (tx_state == TX_SEND) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    tx_bitidx <= tx_bitidx + 4'd1;
                    if (tx_bitidx == 4'd9) begin
                        // stop bit finished
                        tx_state <= TX_IDLE;
                        txd_o    <= 1'b1;
                    end else if (tx_bitidx < 4'd8) begin
                        txd_o <= tx_shreg[tx_bitidx[2:0]];
                    end else begin
                        txd_o <= 1'b1;   // stop bit
                    end
                end
            end

            tx_count <= tx_count + {2'b0, tx_push} - {2'b0, tx_start};
        end
    end

    // ---------------- Receive side ----------------
    rx_state_t       rx_state;
    logic [5:0]      rx_cnt;
    logic [3:0]      rx_bitidx;
    logic [7:0]      rx_shreg;
    logic [7:0]      rx_mem [0:3];
    logic [1:0]      rx_wptr;
    logic [1:0]      rx_rptr;
    logic [2:0]      rx_count;
    logic            rx_push;
    logic            rx_pop;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rptr];
    assign rx_pop     = rx_rd_i && !rx_empty_o;

    always_comb begin
        rx_push = (rx_state == RX_BUSY) && (rx_cnt == 6'd31) &&
                  (rx_bitidx == 4'd9) && rxd_i && (rx_count != 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state  <= RX_IDLE;
            rx_cnt    <= 6'd0;
            rx_bitidx <= 4'd0;
            rx_shreg  <= 8'd0;
            rx_wptr   <= 2'd0;
            rx_rptr   <= 2'd0;
            rx_count  <= 3'd0;
        end else begin
            if (rx_push) begin
                rx_mem[rx_wptr] <= rx_shreg;
                rx_wptr         <= rx_wptr + 2'd1;
            end
            if (rx_pop) begin
                rx_rptr <= rx_rptr + 2'd1;
            end
            rx_count <= rx_count + {2'b0, rx_push} - {2'b0, rx_pop};

            case (rx_state)
                RX_IDLE: begin
                    if (!rxd_i) begin
                        rx_state  <= RX_BUSY;
                        rx_cnt    <= 6'd0;
                        rx_bitidx <= 4'd0;
                    end
                end
                RX_BUSY: begin
                    rx_cnt <= rx_cnt + 6'd1;
                    if (rx_cnt == 6'd31) begin
                        if (rx_bitidx == 4'd0) begin
                            if (rxd_i) rx_state <= RX_IDLE;   // false start
                        end else if (rx_bitidx < 4'd9) begin
                            rx_shreg[rx_bitidx[2:0] - 3'd1] <= rxd_i;
                        end else begin
                            rx_state <= RX_IDLE;              // stop bit sampled
                        end
                    end
                    if (rx_cnt == 6'd63) begin
                        rx_bitidx <= rx_bitidx + 4'd1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
