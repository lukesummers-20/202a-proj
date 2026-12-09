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
    logic [2:0] tx_count;
    logic       tx_busy;
    logic [5:0] tx_tick;
    logic [3:0] tx_bitidx;
    logic [7:0] tx_sh;
    logic       tx_pop;

    // Start a new frame when idle, data is pending and CTS allows it.
    always_comb begin
        tx_pop = !tx_busy && (tx_count != 3'd0) && !cts_i;
    end

    always_comb begin
        tx_full_o = (tx_count == 3'd4);
    end

    // FIFO storage
    always_ff @(posedge clk) begin
        if (tx_wr_i) begin
            tx_mem[tx_wp] <= tx_data_i;
        end
    end

    // FIFO pointers and count
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_count <= 3'd0;
        end else begin
            if (tx_wr_i) tx_wp <= tx_wp + 2'd1;
            if (tx_pop)  tx_rp <= tx_rp + 2'd1;
            if (tx_wr_i && !tx_pop)
                tx_count <= tx_count + 3'd1;
            else if (tx_pop && !tx_wr_i)
                tx_count <= tx_count - 3'd1;
        end
    end

    // Frame transmitter
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy   <= 1'b0;
            tx_tick   <= 6'd0;
            tx_bitidx <= 4'd0;
            tx_sh     <= 8'd0;
            txd_o     <= 1'b1;
        end else if (tx_pop) begin
            tx_busy   <= 1'b1;
            tx_tick   <= 6'd0;
            tx_bitidx <= 4'd0;
            tx_sh     <= tx_mem[tx_rp];
            txd_o     <= 1'b0;             // start bit
        end else if (tx_busy) begin
            tx_tick <= tx_tick + 6'd1;
            if (tx_tick == 6'd63) begin
                if (tx_bitidx == 4'd9) begin
                    tx_busy <= 1'b0;
                    txd_o   <= 1'b1;      // idle after stop bit
                end else begin
                    tx_bitidx <= tx_bitidx + 4'd1;
                    if (tx_bitidx == 4'd8)
                        txd_o <= 1'b1;    // stop bit
                    else
                        txd_o <= tx_sh[tx_bitidx[2:0]];
                end
            end
        end else begin
            txd_o <= 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic [7:0] rx_mem [0:3];
    logic [1:0] rx_wp;
    logic [1:0] rx_rp;
    logic [2:0] rx_count;
    logic       rx_busy;
    logic [5:0] rx_tick;
    logic [3:0] rx_bitidx;
    logic [7:0] rx_sh;
    logic       rx_push;

    always_comb begin
        rx_push = rx_busy && (rx_tick == 6'd32) && (rx_bitidx == 4'd9) && (rx_count != 3'd4);
    end

    always_comb begin
        rx_empty_o = (rx_count == 3'd0);
        rts_o      = (rx_count == 3'd4);
        rx_data_o  = rx_mem[rx_rp];
    end

    // FIFO storage
    always_ff @(posedge clk) begin
        if (rx_push) begin
            rx_mem[rx_wp] <= rx_sh;
        end
    end

    // FIFO pointers and count
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_count <= 3'd0;
        end else begin
            if (rx_push) rx_wp <= rx_wp + 2'd1;
            if (rx_rd_i) rx_rp <= rx_rp + 2'd1;
            if (rx_push && !rx_rd_i)
                rx_count <= rx_count + 3'd1;
            else if (rx_rd_i && !rx_push)
                rx_count <= rx_count - 3'd1;
        end
    end

    // Frame receiver: samples at mid-bit (tick 32), bit period 64 cycles
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_busy   <= 1'b0;
            rx_tick   <= 6'd0;
            rx_bitidx <= 4'd0;
            rx_sh     <= 8'd0;
        end else if (rx_busy) begin
            rx_tick <= rx_tick + 6'd1;
            if (rx_tick == 6'd32) begin
                if (rx_bitidx == 4'd9) begin
                    rx_busy <= 1'b0;      // stop bit sampled, frame done
                end else if (rx_bitidx >= 4'd1) begin
                    rx_sh <= {rxd_i, rx_sh[7:1]};
                end
            end
            if (rx_tick == 6'd63) begin
                rx_tick   <= 6'd0;
                rx_bitidx <= rx_bitidx + 4'd1;
            end
        end else if (!rxd_i) begin
            // start bit detected
            rx_busy   <= 1'b1;
            rx_tick   <= 6'd0;
            rx_bitidx <= 4'd0;
        end
    end

endmodule
