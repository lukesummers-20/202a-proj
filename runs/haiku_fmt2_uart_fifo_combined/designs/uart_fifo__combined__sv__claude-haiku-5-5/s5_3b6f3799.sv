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

    typedef enum logic [0:0] {TX_IDLE, TX_BUSY} tx_state_t;
    typedef enum logic [0:0] {RX_IDLE, RX_BUSY} rx_state_t;

    // ---------------- Transmit side ----------------
    tx_state_t       tx_state;
    logic [7:0]      tx_mem [0:3];
    logic [1:0]      tx_wp, tx_rp;
    logic [2:0]      tx_cnt;
    logic [5:0]      tx_phase;
    logic [3:0]      tx_bit;
    logic [9:0]      tx_frame;
    logic            tx_pop;
    logic            tx_push;

    assign tx_push = tx_wr_i;
    assign tx_full_o = (tx_cnt == 3'd4);

    always_comb begin
        if (tx_state == TX_BUSY)
            txd_o = tx_frame[tx_bit];
        else
            txd_o = 1'b1;
    end

    always_comb begin
        tx_pop = (tx_state == TX_IDLE) && !cts_i && (tx_cnt != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state <= TX_IDLE;
            tx_wp    <= 2'd0;
            tx_rp    <= 2'd0;
            tx_cnt   <= 3'd0;
            tx_phase <= 6'd0;
            tx_bit   <= 4'd0;
            tx_frame <= 10'h3FF;
        end else begin
            if (tx_push) begin
                tx_mem[tx_wp] <= tx_data_i;
                tx_wp <= tx_wp + 2'd1;
            end

            if (tx_pop) begin
                tx_frame <= {1'b1, tx_mem[tx_rp], 1'b0};
                tx_rp    <= tx_rp + 2'd1;
                tx_phase <= 6'd0;
                tx_bit   <= 4'd0;
                tx_state <= TX_BUSY;
            end else if (tx_state == TX_BUSY) begin
                tx_phase <= tx_phase + 6'd1;
                if (tx_phase == 6'd63) begin
                    tx_bit <= tx_bit + 4'd1;
                    if (tx_bit == 4'd9)
                        tx_state <= TX_IDLE;
                end
            end

            case ({tx_push, tx_pop})
                2'b10:   tx_cnt <= tx_cnt + 3'd1;
                2'b01:   tx_cnt <= tx_cnt - 3'd1;
                default: tx_cnt <= tx_cnt;
            endcase
        end
    end

    // ---------------- Receive side ----------------
    rx_state_t       rx_state;
    logic [9:0]      rx_cnt;
    logic [7:0]      rx_sh;
    logic            rx_push;
    logic [7:0]      rx_mem [0:3];
    logic [1:0]      rx_wp, rx_rp;
    logic [2:0]      rx_fc;
    logic            rx_pop;

    assign rx_empty_o = (rx_fc == 3'd0);
    assign rx_data_o  = rx_mem[rx_rp];
    assign rts_o      = (rx_fc == 3'd4);

    always_comb begin
        rx_push = (rx_state == RX_BUSY) && (rx_cnt == 10'd608);
        rx_pop  = rx_rd_i && (rx_fc != 3'd0);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state <= RX_IDLE;
            rx_cnt   <= 10'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_fc    <= 3'd0;
        end else begin
            // frame reception
            if (rx_state == RX_IDLE) begin
                if (!rxd_i) begin
                    rx_state <= RX_BUSY;
                    rx_cnt   <= 10'd1;
                end
            end else begin
                rx_cnt <= rx_cnt + 10'd1;
                if (rx_cnt[5:0] == 6'd32) begin
                    // mid-bit sample; bit index = rx_cnt[9:6]
                    if (rx_cnt[9:6] >= 4'd1 && rx_cnt[9:6] <= 4'd8)
                        rx_sh <= {rxd_i, rx_sh[7:1]};
                end
                if (rx_cnt == 10'd608)
                    rx_state <= RX_IDLE;
            end

            // FIFO write / read
            if (rx_push && (rx_fc != 3'd4)) begin
                rx_mem[rx_wp] <= rx_sh;
                rx_wp <= rx_wp + 2'd1;
            end

            if (rx_pop)
                rx_rp <= rx_rp + 2'd1;

            case ({(rx_push && (rx_fc != 3'd4)), rx_pop})
                2'b10:   rx_fc <= rx_fc + 3'd1;
                2'b01:   rx_fc <= rx_fc - 3'd1;
                default: rx_fc <= rx_fc;
            endcase
        end
    end

endmodule
