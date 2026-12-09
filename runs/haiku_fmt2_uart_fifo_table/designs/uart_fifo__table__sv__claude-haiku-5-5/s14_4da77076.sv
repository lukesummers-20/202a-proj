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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

    // ------------------------------------------------------------------
    // Transmit side
    // ------------------------------------------------------------------
    state_t       tx_st;
    logic [7:0]   txmem [0:3];
    logic [1:0]   tx_wp, tx_rp;
    logic [2:0]   tx_cnt;
    logic [9:0]   tx_cyc;
    logic [9:0]   tx_sh;

    logic tx_start;
    logic tx_push;

    assign tx_start = (tx_st == S_IDLE) && !cts_i && (tx_cnt != 3'd0);
    assign tx_push  = tx_wr_i && (tx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_st  <= S_IDLE;
            tx_wp  <= 2'd0;
            tx_rp  <= 2'd0;
            tx_cnt <= 3'd0;
            tx_cyc <= 10'd0;
            tx_sh  <= 10'h3FF;
        end else begin
            if (tx_push) begin
                txmem[tx_wp] <= tx_data_i;
                tx_wp        <= tx_wp + 2'd1;
            end
            if (tx_start) begin
                tx_rp  <= tx_rp + 2'd1;
                tx_sh  <= {1'b1, txmem[tx_rp], 1'b0};
                tx_st  <= S_BUSY;
                tx_cyc <= 10'd0;
            end else if (tx_st == S_BUSY) begin
                tx_cyc <= tx_cyc + 10'd1;
                if (tx_cyc == 10'd639)
                    tx_st <= S_IDLE;
            end
            tx_cnt <= tx_cnt + {2'b00, tx_push} - {2'b00, tx_start};
        end
    end

    assign txd_o      = (tx_st == S_BUSY) ? tx_sh[tx_cyc[9:6]] : 1'b1;
    assign tx_full_o  = (tx_cnt == 3'd4);

    // ------------------------------------------------------------------
    // Receive side
    // ------------------------------------------------------------------
    logic [1:0]   rxd_sync;
    logic         rxd_s;
    state_t       rx_st;
    logic [9:0]   rx_cyc;
    logic [7:0]   rx_sh;
    logic [7:0]   rxmem [0:3];
    logic [1:0]   rx_wp, rx_rp;
    logic [2:0]   rx_cnt;

    logic rx_start;
    logic rx_done;
    logic rx_push;
    logic rx_sample;
    logic rx_data_bit;

    assign rxd_s     = rxd_sync[1];
    assign rx_start  = (rx_st == S_IDLE) && !rxd_s;
    assign rx_sample = (rx_st == S_BUSY) && (rx_cyc[5:0] == 6'd32);
    assign rx_done   = (rx_st == S_BUSY) && (rx_cyc == 10'd608);
    assign rx_push   = rx_done && (rx_cnt != 3'd4);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync <= 2'b11;
            rx_st    <= S_IDLE;
            rx_cyc   <= 10'd0;
            rx_sh    <= 8'd0;
            rx_wp    <= 2'd0;
            rx_rp    <= 2'd0;
            rx_cnt   <= 3'd0;
        end else begin
            rxd_sync <= {rxd_sync[0], rxd_i};

            if (rx_start) begin
                rx_st  <= S_BUSY;
                rx_cyc <= 10'd0;
            end else if (rx_st == S_BUSY) begin
                rx_cyc <= rx_cyc + 10'd1;
                if (rx_done)
                    rx_st <= S_IDLE;
            end

            if (rx_sample && (rx_cyc[9:6] >= 4'd1) && (rx_cyc[9:6] <= 4'd8))
                rx_sh <= {rxd_s, rx_sh[7:1]};

            if (rx_push) begin
                rxmem[rx_wp] <= rx_sh;
                rx_wp        <= rx_wp + 2'd1;
            end
            if (rx_rd_i) begin
                rx_rp <= rx_rp + 2'd1;
            end
            rx_cnt <= rx_cnt + {2'b00, rx_push} - {2'b00, rx_rd_i};
        end
    end

    assign rx_data_o  = rxmem[rx_rp];
    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o      = (rx_cnt == 3'd4);

endmodule
