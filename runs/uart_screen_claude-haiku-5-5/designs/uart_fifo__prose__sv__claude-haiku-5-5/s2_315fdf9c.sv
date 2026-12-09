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
    // Transmit side
    // ------------------------------------------------------------------
    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    tx_state_t tx_state;

    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;
    logic [5:0] tx_cnt;     // clk cycles within current bit (0..63)
    logic [3:0] tx_bit;     // 0 = start, 1..8 = data, 9 = stop
    logic [7:0] tx_sh;

    logic tx_wr;
    logic tx_done;
    logic tx_start;

    assign tx_full_o = (tx_count == 3'd4);
    assign tx_wr     = tx_wr_i && !tx_full_o;
    assign tx_done   = (tx_state == T_BUSY) && (tx_cnt == 6'd63) && (tx_bit == 4'd9);
    assign tx_start  = !cts_i && (tx_count != 3'd0) &&
                       ((tx_state == T_IDLE) || tx_done);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state  <= T_IDLE;
            txd_o     <= 1'b1;
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
            tx_cnt    <= 6'd0;
            tx_bit    <= 4'd0;
            tx_sh     <= 8'd0;
        end else begin
            if (tx_wr) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr         <= tx_wr_ptr + 2'd1;
            end

            if (tx_start) begin
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
                tx_state  <= T_BUSY;
                txd_o     <= 1'b0;          // start bit
                tx_bit    <= 4'd0;
                tx_cnt    <= 6'd0;
                tx_sh     <= tx_mem[tx_rd_ptr];
            end else if (tx_state == T_BUSY) begin
                tx_cnt <= tx_cnt + 6'd1;
                if (tx_cnt == 6'd63) begin
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit <= 4'd7) begin
                        txd_o <= tx_sh[0];
                        tx_sh <= {1'b0, tx_sh[7:1]};
                    end else if (tx_bit == 4'd8) begin
                        txd_o <= 1'b1;      // stop bit
                    end else begin
                        tx_state <= T_IDLE; // stop bit finished
                    end
                end
            end

            if (tx_wr && !tx_start)
                tx_count <= tx_count + 3'd1;
            else if (!tx_wr && tx_start)
                tx_count <= tx_count - 3'd1;
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rx_s1;
    logic       rx_s2;
    logic       rx_busy;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;     // 0 = start, 1..8 = data, 9 = stop
    logic [7:0] rx_sh;

    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;

    logic rx_push;
    logic rx_pop;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rd_ptr];
    assign rx_pop     = rx_rd_i && !rx_empty_o;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_s1     <= 1'b1;
            rx_s2     <= 1'b1;
            rx_busy   <= 1'b0;
            rx_cnt    <= 6'd0;
            rx_bit    <= 4'd0;
            rx_sh     <= 8'd0;
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
            rx_push   <= 1'b0;
        end else begin
            rx_s1 <= rxd_i;
            rx_s2 <= rx_s1;

            rx_push <= 1'b0;

            if (!rx_busy) begin
                if (rx_s2 == 1'b0) begin
                    rx_busy <= 1'b1;
                    rx_cnt  <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 6'd1;
                if (rx_cnt == 6'd31) begin
                    rx_bit <= rx_bit + 4'd1;
                    if (rx_bit == 4'd0) begin
                        // verify start bit is still low at mid-bit
                        if (rx_s2 == 1'b1)
                            rx_busy <= 1'b0;
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rx_s2, rx_sh[7:1]};
                    end else begin
                        // stop bit sample: end of frame
                        rx_busy <= 1'b0;
                        if (rx_s2 == 1'b1)
                            rx_push <= 1'b1;
                    end
                end
            end

            // Store received byte if there is room
            if (rx_push && (rx_count != 3'd4)) begin
                rx_mem[rx_wr_ptr] <= rx_sh;
                rx_wr_ptr         <= rx_wr_ptr + 2'd1;
            end

            if (rx_pop)
                rx_rd_ptr <= rx_rd_ptr + 2'd1;

            if ((rx_push && (rx_count != 3'd4)) && !rx_pop)
                rx_count <= rx_count + 3'd1;
            else if (!(rx_push && (rx_count != 3'd4)) && rx_pop)
                rx_count <= rx_count - 3'd1;
        end
    end

endmodule
