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

    typedef enum logic [0:0] {T_IDLE = 1'b0, T_BUSY = 1'b1} tx_state_t;
    typedef enum logic [0:0] {R_IDLE = 1'b0, R_BUSY = 1'b1} rx_state_t;

    tx_state_t tx_state;
    rx_state_t rx_state;

    // Transmit FIFO
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;
    logic       tx_push;
    logic       tx_pop;
    logic       tx_start;

    // Transmit framing
    logic [5:0] tx_tmr;
    logic [3:0] tx_bit;
    logic [7:0] tx_shreg;

    // Receive FIFO
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;
    logic       rx_push;
    logic       rx_pop;

    // Receive framing
    logic [5:0] rx_tmr;
    logic [3:0] rx_bit;
    logic [7:0] rx_shreg;
    logic       rx_sample;

    // Output assignments
    assign tx_full_o  = (tx_count == 3'd4);
    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rd_ptr];

    // Combinational control
    assign tx_push  = tx_wr_i && !tx_full_o;
    assign tx_start = (tx_state == T_IDLE) && !cts_i && (tx_count != 3'd0);
    assign tx_pop   = tx_start;

    assign rx_sample = (rx_state == R_BUSY) && (rx_tmr == 6'd31);
    assign rx_push   = rx_sample && (rx_bit == 4'd9) && (rx_count != 3'd4);
    assign rx_pop    = rx_rd_i && (rx_count != 3'd0);

    // ---------------- Transmitter ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state  <= T_IDLE;
            txd_o     <= 1'b1;
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
            tx_tmr    <= 6'd0;
            tx_bit    <= 4'd0;
            tx_shreg  <= 8'd0;
        end else begin
            // FIFO write
            if (tx_push) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
            end
            // FIFO count
            if (tx_push && !tx_pop)
                tx_count <= tx_count + 3'd1;
            else if (tx_pop && !tx_push)
                tx_count <= tx_count - 3'd1;

            // Frame generation
            if (tx_state == T_IDLE) begin
                txd_o <= 1'b1;
                if (tx_start) begin
                    tx_state  <= T_BUSY;
                    tx_bit    <= 4'd0;
                    tx_tmr    <= 6'd0;
                    tx_shreg  <= tx_mem[tx_rd_ptr];
                    tx_rd_ptr <= tx_rd_ptr + 2'd1;
                    txd_o     <= 1'b0;   // start bit begins
                end
            end else begin
                if (tx_tmr == 6'd63) begin
                    tx_tmr <= 6'd0;
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit < 4'd8)
                        txd_o <= tx_shreg[tx_bit[2:0]];
                    else if (tx_bit == 4'd8)
                        txd_o <= 1'b1;      // stop bit
                    else begin
                        tx_state <= T_IDLE; // stop bit finished
                        txd_o    <= 1'b1;
                    end
                end else begin
                    tx_tmr <= tx_tmr + 6'd1;
                end
            end
        end
    end

    // ---------------- Receiver ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state  <= R_IDLE;
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
            rx_tmr    <= 6'd0;
            rx_bit    <= 4'd0;
            rx_shreg  <= 8'd0;
        end else begin
            // FIFO write
            if (rx_push) begin
                rx_mem[rx_wr_ptr] <= rx_shreg;
                rx_wr_ptr <= rx_wr_ptr + 2'd1;
            end
            // FIFO read
            if (rx_pop)
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
            // FIFO count
            if (rx_push && !rx_pop)
                rx_count <= rx_count + 3'd1;
            else if (rx_pop && !rx_push)
                rx_count <= rx_count - 3'd1;

            // Frame reception
            if (rx_state == R_IDLE) begin
                if (!rxd_i) begin
                    rx_state <= R_BUSY;
                    rx_tmr   <= 6'd0;
                    rx_bit   <= 4'd0;
                end
            end else begin
                if (rx_tmr == 6'd63) begin
                    rx_tmr <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_tmr <= rx_tmr + 6'd1;
                end

                if (rx_sample) begin
                    if (rx_bit == 4'd0) begin
                        // start bit check
                        if (rxd_i)
                            rx_state <= R_IDLE; // false start
                    end else if (rx_bit <= 4'd8) begin
                        rx_shreg <= {rxd_i, rx_shreg[7:1]};
                    end else begin
                        // stop bit sample: frame complete
                        rx_state <= R_IDLE;
                    end
                end
            end
        end
    end

endmodule
