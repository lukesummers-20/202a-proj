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
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_count;

    logic       tx_busy;
    logic [5:0] tx_cnt;      // clk cycles within current bit (0..63)
    logic [3:0] tx_bit;      // 0 start, 1..8 data, 9 stop
    logic [7:0] tx_sh;       // data shift register
    logic       tx_pop;

    assign tx_full_o = (tx_count == 3'd4);

    always_comb begin
        tx_pop = (!tx_busy) && (!cts_i) && (tx_count != 3'd0);
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxs1;
    logic       rxs;          // synchronised rxd
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_count;

    logic       rx_active;
    logic [9:0] rx_cnt;      // clk cycles since start bit detection
    logic [7:0] rx_sh;
    logic       rx_push;
    logic       rx_pop;

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_comb begin
        rx_pop = rx_rd_i && (rx_count != 3'd0);
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp     <= 2'd0;
            tx_rp     <= 2'd0;
            tx_count  <= 3'd0;
            tx_busy   <= 1'b0;
            tx_cnt    <= 6'd0;
            tx_bit    <= 4'd0;
            tx_sh     <= 8'd0;
            txd_o     <= 1'b1;

            rxs1      <= 1'b1;
            rxs       <= 1'b1;
            rx_wp     <= 2'd0;
            rx_rp     <= 2'd0;
            rx_count  <= 3'd0;
            rx_active <= 1'b0;
            rx_cnt    <= 10'd0;
            rx_sh     <= 8'd0;
        end else begin
            // ---------------- input synchroniser ----------------
            rxs1 <= rxd_i;
            rxs  <= rxs1;

            // ---------------- transmit FIFO ----------------
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_pop) begin
                tx_rp <= tx_rp + 2'd1;
            end
            case ({tx_wr_i, tx_pop})
                2'b10:   tx_count <= tx_count + 3'd1;
                2'b01:   tx_count <= tx_count - 3'd1;
                default: tx_count <= tx_count;
            endcase

            // ---------------- transmitter ----------------
            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    txd_o   <= 1'b0;      // start bit begins
                    tx_cnt  <= 6'd0;
                    tx_bit  <= 4'd0;
                    tx_sh   <= tx_mem[tx_rp];
                end
            end else begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                        tx_bit  <= 4'd0;
                    end else if (tx_bit == 4'd8) begin
                        tx_bit <= 4'd9;
                        txd_o  <= 1'b1;   // stop bit
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b0, tx_sh[7:1]};
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end

            // ---------------- receiver ----------------
            rx_push = 1'b0;
            if (!rx_active) begin
                if (!rxs) begin
                    rx_active <= 1'b1;   // start bit detected
                    rx_cnt    <= 10'd0;
                end
            end else begin
                rx_cnt <= rx_cnt + 10'd1;
                if (rx_cnt[5:0] == 6'd31) begin   // mid-bit sample point
                    case (rx_cnt[9:6])
                        4'd0: begin
                            if (rxs) rx_active <= 1'b0;   // false start
                        end
                        4'd1, 4'd2, 4'd3, 4'd4,
                        4'd5, 4'd6, 4'd7, 4'd8: begin
                            rx_sh <= {rxs, rx_sh[7:1]};
                        end
                        4'd9: begin
                            rx_active <= 1'b0;
                            if (rxs && (rx_count != 3'd4))
                                rx_push = 1'b1;
                        end
                        default: rx_active <= 1'b0;
                    endcase
                end
            end

            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_pop) begin
                rx_rp <= rx_rp + 2'd1;
            end
            case ({rx_push, rx_pop})
                2'b10:   rx_count <= rx_count + 3'd1;
                2'b01:   rx_count <= rx_count - 3'd1;
                default: rx_count <= rx_count;
            endcase
        end
    end

endmodule
