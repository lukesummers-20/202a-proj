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
    logic [1:0] tx_wr_ptr;
    logic [1:0] tx_rd_ptr;
    logic [2:0] tx_count;
    logic       tx_busy;
    logic [5:0] tx_cnt;
    logic [3:0] tx_bit;
    logic [8:0] tx_sh;
    logic       tx_start;

    assign tx_start = !tx_busy && !cts_i && (tx_count != 3'd0);

    always_comb begin
        tx_full_o = (tx_count == 3'd4);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= 2'd0;
            tx_rd_ptr <= 2'd0;
            tx_count  <= 3'd0;
            tx_busy   <= 1'b0;
            tx_cnt    <= 6'd0;
            tx_bit    <= 4'd0;
            tx_sh     <= 9'd0;
            txd_o     <= 1'b1;
        end else begin
            if (tx_wr_i) begin
                tx_mem[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 2'd1;
            end

            if (tx_start) begin
                tx_rd_ptr <= tx_rd_ptr + 2'd1;
            end

            tx_count <= tx_count + {2'b00, tx_wr_i} - {2'b00, tx_start};

            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_sh   <= {1'b1, tx_mem[tx_rd_ptr]};
                txd_o   <= 1'b0;
                tx_cnt  <= 6'd0;
                tx_bit  <= 4'd0;
            end else if (tx_busy) begin
                if (tx_cnt == 6'd63) begin
                    tx_cnt <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_o  <= tx_sh[0];
                        tx_sh  <= {1'b0, tx_sh[8:1]};
                    end
                end else begin
                    tx_cnt <= tx_cnt + 6'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rx_q1;
    logic       rx_q;
    logic       rx_act;
    logic [5:0] rx_cnt;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic [7:0] rx_mem [4];
    logic [1:0] rx_wr_ptr;
    logic [1:0] rx_rd_ptr;
    logic [2:0] rx_count;
    logic       rx_push;
    logic       rx_push_ok;

    assign rx_push_ok = rx_push && (rx_count != 3'd4);

    always_comb begin
        rx_empty_o = (rx_count == 3'd0);
        rts_o      = (rx_count == 3'd4);
        rx_data_o  = rx_mem[rx_rd_ptr];
    end

    // input synchroniser
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_q1 <= 1'b1;
            rx_q  <= 1'b1;
        end else begin
            rx_q1 <= rxd_i;
            rx_q  <= rx_q1;
        end
    end

    // receive frame state machine and FIFO
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_act    <= 1'b0;
            rx_cnt    <= 6'd0;
            rx_bit    <= 4'd0;
            rx_sh     <= 8'd0;
            rx_wr_ptr <= 2'd0;
            rx_rd_ptr <= 2'd0;
            rx_count  <= 3'd0;
            rx_push   <= 1'b0;
        end else begin
            rx_push <= 1'b0;

            if (!rx_act) begin
                if (!rx_q) begin
                    rx_act <= 1'b1;
                    rx_cnt <= 6'd0;
                    rx_bit <= 4'd0;
                end
            end else begin
                if (rx_cnt == 6'd63) begin
                    rx_cnt <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_cnt <= rx_cnt + 6'd1;
                end

                if (rx_cnt == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        // start bit: nothing to store
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rx_q, rx_sh[7:1]};
                    end else begin
                        // stop bit sampled: deliver the byte
                        rx_push <= 1'b1;
                        rx_act  <= 1'b0;
                    end
                end
            end

            if (rx_push_ok) begin
                rx_wr_ptr <= rx_wr_ptr + 2'd1;
            end
            if (rx_rd_i) begin
                rx_rd_ptr <= rx_rd_ptr + 2'd1;
            end
            rx_count <= rx_count + {2'b00, rx_push_ok} - {2'b00, rx_rd_i};
        end
    end

    // receive FIFO storage (written only on delivery)
    always_ff @(posedge clk) begin
        if (rx_push_ok) begin
            rx_mem[rx_wr_ptr] <= rx_sh;
        end
    end

endmodule
