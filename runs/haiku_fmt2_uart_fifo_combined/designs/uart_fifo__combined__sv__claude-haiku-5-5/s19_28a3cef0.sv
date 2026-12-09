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

    typedef enum logic [0:0] {IDLE = 1'b0, BUSY = 1'b1} frame_state_t;

    // ---------------- Transmit side ----------------
    logic [7:0] tx_mem [4];
    logic [1:0] tx_wp, tx_rp;
    logic [2:0] tx_count;
    frame_state_t tx_state;
    logic [5:0] tx_tick;
    logic [3:0] tx_bitidx;
    logic [7:0] tx_sh;
    logic       tx_start;
    logic       txd_r;

    assign tx_full_o = (tx_count == 3'd4);
    assign txd_o     = txd_r;

    always_comb begin
        tx_start = (tx_state == IDLE) && !cts_i && (tx_count != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp     <= 2'd0;
            tx_rp     <= 2'd0;
            tx_count  <= 3'd0;
            tx_state  <= IDLE;
            tx_tick   <= 6'd0;
            tx_bitidx <= 4'd0;
            tx_sh     <= 8'd0;
            txd_r     <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp         <= tx_wp + 2'd1;
            end
            if (tx_start) begin
                tx_rp <= tx_rp + 2'd1;
            end
            tx_count <= tx_count + {2'b0, tx_wr_i} - {2'b0, tx_start};

            case (tx_state)
                IDLE: begin
                    if (tx_start) begin
                        tx_state  <= BUSY;
                        tx_tick   <= 6'd0;
                        tx_bitidx <= 4'd0;
                        txd_r     <= 1'b0;
                        tx_sh     <= tx_mem[tx_rp];
                    end
                end
                BUSY: begin
                    if (tx_tick == 6'd63) begin
                        tx_tick <= 6'd0;
                        if (tx_bitidx == 4'd9) begin
                            tx_state <= IDLE;
                            txd_r    <= 1'b1;
                        end else begin
                            tx_bitidx <= tx_bitidx + 4'd1;
                            if (tx_bitidx == 4'd8)
                                txd_r <= 1'b1;
                            else
                                txd_r <= tx_sh[tx_bitidx[2:0]];
                        end
                    end else begin
                        tx_tick <= tx_tick + 6'd1;
                    end
                end
                default: tx_state <= IDLE;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    logic rxd_s1, rxd_s2;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_s1 <= 1'b1;
            rxd_s2 <= 1'b1;
        end else begin
            rxd_s1 <= rxd_i;
            rxd_s2 <= rxd_s1;
        end
    end

    logic [7:0] rx_mem [4];
    logic [1:0] rx_wp, rx_rp;
    logic [2:0] rx_count;
    frame_state_t rx_state;
    logic [5:0] rx_tick;
    logic [3:0] rx_bitidx;
    logic [7:0] rx_sh;
    logic       rx_push;

    always_comb begin
        rx_push = (rx_state == BUSY) && (rx_tick == 6'd31) && (rx_bitidx == 4'd9);
    end

    assign rx_empty_o = (rx_count == 3'd0);
    assign rts_o      = (rx_count == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp     <= 2'd0;
            rx_rp     <= 2'd0;
            rx_count  <= 3'd0;
            rx_state  <= IDLE;
            rx_tick   <= 6'd0;
            rx_bitidx <= 4'd0;
            rx_sh     <= 8'd0;
        end else begin
            if (rx_push && (rx_count != 3'd4)) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp         <= rx_wp + 2'd1;
            end
            if (rx_rd_i) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_count <= rx_count + {2'b0, (rx_push && (rx_count != 3'd4))} - {2'b0, rx_rd_i};

            case (rx_state)
                IDLE: begin
                    if (!rxd_s2) begin
                        rx_state  <= BUSY;
                        rx_tick   <= 6'd0;
                        rx_bitidx <= 4'd0;
                    end
                end
                BUSY: begin
                    if (rx_tick == 6'd63) begin
                        rx_tick   <= 6'd0;
                        rx_bitidx <= rx_bitidx + 4'd1;
                    end else begin
                        rx_tick <= rx_tick + 6'd1;
                    end

                    if (rx_tick == 6'd31) begin
                        if (rx_bitidx == 4'd0) begin
                            // start bit check: false start if line is high
                            if (rxd_s2) rx_state <= IDLE;
                        end else if (rx_bitidx <= 4'd8) begin
                            rx_sh <= {rxd_s2, rx_sh[7:1]};
                        end else begin
                            // stop bit sample: frame complete
                            rx_state <= IDLE;
                        end
                    end
                end
                default: rx_state <= IDLE;
            endcase
        end
    end

endmodule
