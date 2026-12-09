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

    typedef enum logic [0:0] {T_IDLE, T_BUSY} tx_state_t;
    typedef enum logic [0:0] {R_IDLE, R_BUSY} rx_state_t;

    // ---------------- Transmit side ----------------
    tx_state_t       tx_state;
    logic [7:0]      tx_mem [4];
    logic [1:0]      tx_wptr;
    logic [1:0]      tx_rptr;
    logic [2:0]      tx_count;
    logic [5:0]      tx_cnt;
    logic [3:0]      tx_bitcnt;
    logic [8:0]      tx_sh;
    logic            tx_pop;
    logic            tx_frame_end;

    assign tx_full_o   = (tx_count == 3'd4);
    assign tx_frame_end = (tx_state == T_BUSY) && (tx_cnt == 6'd63) && (tx_bitcnt == 4'd9);

    // Transmit FIFO data storage (no reset needed)
    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            tx_mem[tx_wptr] <= tx_data_i;
        end
    end

    // Transmit control
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state  <= T_IDLE;
            tx_wptr   <= 2'd0;
            tx_rptr   <= 2'd0;
            tx_count  <= 3'd0;
            tx_cnt    <= 6'd0;
            tx_bitcnt <= 4'd0;
            tx_sh     <= 9'h1FF;
            txd_o     <= 1'b1;
            tx_pop    <= 1'b0;
        end else begin
            tx_pop <= 1'b0;
            if (tx_wr_i) begin
                tx_wptr <= tx_wptr + 2'd1;
            end

            if ((tx_state == T_IDLE) || tx_frame_end) begin
                if (!cts_i && (tx_count != 3'd0)) begin
                    tx_state  <= T_BUSY;
                    txd_o     <= 1'b0;
                    tx_sh     <= {1'b1, tx_mem[tx_rptr]};
                    tx_rptr   <= tx_rptr + 2'd1;
                    tx_pop    <= 1'b1;
                    tx_cnt    <= 6'd0;
                    tx_bitcnt <= 4'd0;
                end else begin
                    tx_state <= T_IDLE;
                    txd_o    <= 1'b1;
                end
            end else begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    tx_bitcnt <= tx_bitcnt + 4'd1;
                    txd_o     <= tx_sh[0];
                    tx_sh     <= {1'b1, tx_sh[8:1]};
                end
            end

            tx_count <= tx_count + {2'b00, tx_wr_i} - {2'b00, tx_pop};
        end
    end

    // ---------------- Receive side ----------------
    rx_state_t       rx_state;
    logic            rx_s1, rx_s2;
    logic [5:0]      rx_cnt;
    logic [3:0]      rx_bitcnt;
    logic [7:0]      rx_sh;
    logic [7:0]      rx_mem [4];
    logic [1:0]      rx_wptr;
    logic [1:0]      rx_rptr;
    logic [2:0]      rx_count;
    logic            rx_store;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rptr];

    assign rx_store = (rx_state == R_BUSY) && (rx_cnt == 6'd31) &&
                      (rx_bitcnt == 4'd9) && (rx_count != 3'd4);

    // Receive FIFO data storage (no reset needed)
    always_ff @(posedge clk) begin
        if (rx_store) begin
            rx_mem[rx_wptr] <= rx_sh;
        end
    end

    // Input synchronizer
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1 <= 1'b1;
            rx_s2 <= 1'b1;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;
        end
    end

    // Receive control
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state  <= R_IDLE;
            rx_cnt    <= 6'd0;
            rx_bitcnt <= 4'd0;
            rx_sh     <= 8'd0;
            rx_wptr   <= 2'd0;
            rx_rptr   <= 2'd0;
            rx_count  <= 3'd0;
        end else begin
            if (rx_state == R_IDLE) begin
                if (rx_s2 == 1'b0) begin
                    rx_state  <= R_BUSY;
                    rx_cnt    <= 6'd0;
                    rx_bitcnt <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd63) begin
                    rx_cnt    <= 6'd0;
                    rx_bitcnt <= rx_bitcnt + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end

                if (rx_cnt == 6'd31) begin
                    if (rx_bitcnt == 4'd0) begin
                        // start bit middle: abort if not really a start bit
                        if (rx_s2 == 1'b1) begin
                            rx_state <= R_IDLE;
                        end
                    end else if (rx_bitcnt <= 4'd8) begin
                        rx_sh <= {rx_s2, rx_sh[7:1]};
                    end else begin
                        // stop bit middle: frame complete
                        rx_state <= R_IDLE;
                    end
                end
            end

            if (rx_store) begin
                rx_wptr <= rx_wptr + 2'd1;
            end
            if (rx_rd_i) begin
                rx_rptr <= rx_rptr + 2'd1;
            end
            rx_count <= rx_count + {2'b00, rx_store} - {2'b00, rx_rd_i};
        end
    end

endmodule
