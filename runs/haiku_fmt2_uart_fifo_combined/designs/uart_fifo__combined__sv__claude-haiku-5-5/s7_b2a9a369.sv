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
    logic [7:0] tx_mem [0:3];
    logic [1:0] tx_wp;
    logic [1:0] tx_rp;
    logic [2:0] tx_cnt;
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bit;
    logic [9:0] tx_sh;
    logic       tx_pop;

    assign tx_full_o = (tx_cnt == 3'd4);
    assign tx_pop    = !tx_busy && !cts_i && (tx_cnt != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp   <= 2'd0;
            tx_rp   <= 2'd0;
            tx_cnt  <= 3'd0;
            tx_busy <= 1'b0;
            tx_tick <= 6'd0;
            tx_bit  <= 4'd0;
            tx_sh   <= 10'h3FF;
            txd_o   <= 1'b1;
        end else begin
            // FIFO write
            if (tx_wr_i) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end
            // FIFO pop
            if (tx_pop) begin
                tx_rp <= tx_rp + 2'd1;
            end
            // count
            if (tx_wr_i && !tx_pop) begin
                tx_cnt <= tx_cnt + 3'd1;
            end else if (!tx_wr_i && tx_pop) begin
                tx_cnt <= tx_cnt - 3'd1;
            end

            // frame sequencing
            if (!tx_busy) begin
                if (tx_pop) begin
                    tx_busy <= 1'b1;
                    tx_sh   <= {1'b1, tx_mem[tx_rp], 1'b0};
                    tx_tick <= 6'd0;
                    tx_bit  <= 4'd0;
                    txd_o   <= 1'b0;
                end else begin
                    txd_o <= 1'b1;
                end
            end else begin
                if (tx_tick == 6'd63) begin
                    tx_tick <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                        txd_o   <= 1'b1;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        txd_o  <= tx_sh[tx_bit + 4'd1];
                    end
                end else begin
                    tx_tick <= tx_tick + 6'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic       rxd_m;
    logic       rxd_s;
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_cnt;
    logic       rx_busy;
    logic [5:0] rx_tick;
    logic [3:0] rx_bit;
    logic [7:0] rx_sh;
    logic       rx_push;

    assign rx_push    = rx_busy && (rx_bit == 4'd9) && (rx_tick == 6'd31) && (rx_cnt != 3'd4);
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);
    assign rx_data_o  = rx_mem[rx_rp];

    // input synchroniser
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_m <= 1'b1;
            rxd_s <= 1'b1;
        end else begin
            rxd_m <= rxd_i;
            rxd_s <= rxd_m;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp   <= 2'd0;
            rx_rp   <= 2'd0;
            rx_cnt  <= 3'd0;
            rx_busy <= 1'b0;
            rx_tick <= 6'd0;
            rx_bit  <= 4'd0;
            rx_sh   <= 8'd0;
        end else begin
            // write on frame completion
            if (rx_push) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end
            // read on host request
            if (rx_rd_i && !rx_empty_o) begin
                rx_rp <= rx_rp + 2'd1;
            end
            // count
            if (rx_push && !(rx_rd_i && !rx_empty_o)) begin
                rx_cnt <= rx_cnt + 3'd1;
            end else if (!rx_push && rx_rd_i && !rx_empty_o) begin
                rx_cnt <= rx_cnt - 3'd1;
            end

            // frame reception
            if (!rx_busy) begin
                if (!rxd_s) begin
                    rx_busy <= 1'b1;
                    rx_tick <= 6'd0;
                    rx_bit  <= 4'd0;
                end
            end else begin
                if (rx_bit == 4'd9 && rx_tick == 6'd31) begin
                    rx_busy <= 1'b0;
                end
                if (rx_tick == 6'd63) begin
                    rx_tick <= 6'd0;
                    rx_bit  <= rx_bit + 4'd1;
                end else begin
                    rx_tick <= rx_tick + 6'd1;
                end
                if (rx_tick == 6'd31 && rx_bit >= 4'd1 && rx_bit <= 4'd8) begin
                    rx_sh <= {rxd_s, rx_sh[7:1]};
                end
            end
        end
    end

endmodule
