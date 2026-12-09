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

    // ---------------- Transmit ----------------
    tx_state_t           tx_st;
    logic [7:0]          txf [0:3];
    logic [1:0]          txw, txr;
    logic [2:0]          txn;
    logic [3:0]          tx_bit;
    logic [5:0]          tx_clk;
    logic [7:0]          tx_sh;
    logic                tx_push;
    logic                tx_start;

    assign tx_full_o = (txn == 3'd4);
    assign tx_push   = tx_wr_i && !tx_full_o;
    assign tx_start  = (tx_st == T_IDLE) && (txn != 3'd0) && !cts_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            txw    <= 2'd0;
            txr    <= 2'd0;
            txn    <= 3'd0;
            tx_st  <= T_IDLE;
            txd_o  <= 1'b1;
            tx_bit <= 4'd0;
            tx_clk <= 6'd0;
            tx_sh  <= 8'd0;
        end else begin
            if (tx_push) begin
                txf[txw] <= tx_data_i;
                txw      <= txw + 2'd1;
            end

            if (tx_start) begin
                txr    <= txr + 2'd1;
                tx_sh  <= txf[txr];
                tx_st  <= T_BUSY;
                txd_o  <= 1'b0;
                tx_bit <= 4'd0;
                tx_clk <= 6'd0;
            end else if (tx_st == T_BUSY) begin
                if (tx_clk == 6'd63) begin
                    tx_clk <= 6'd0;
                    if (tx_bit == 4'd9) begin
                        tx_st <= T_IDLE;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                        if (tx_bit < 4'd8) begin
                            txd_o <= tx_sh[0];
                            tx_sh <= tx_sh >> 1;
                        end else begin
                            txd_o <= 1'b1;  // stop bit
                        end
                    end
                end else begin
                    tx_clk <= tx_clk + 6'd1;
                end
            end

            case ({tx_push, tx_start})
                2'b10:   txn <= txn + 3'd1;
                2'b01:   txn <= txn - 3'd1;
                default: txn <= txn;
            endcase
        end
    end

    // ---------------- Receive ----------------
    logic                rxs1, rxs;
    rx_state_t           rx_st;
    logic [3:0]          rx_bit;
    logic [5:0]          rx_clk;
    logic [7:0]          rx_sh;
    logic [7:0]          rxf [0:3];
    logic [1:0]          rxw, rxr;
    logic [2:0]          rxn;
    logic                rx_push;
    logic                rx_pop;

    assign rx_empty_o = (rxn == 3'd0);
    assign rts_o      = (rxn == 3'd4);
    assign rx_data_o  = rxf[rxr];
    assign rx_push    = (rx_st == R_BUSY) && (rx_clk == 6'd31) && (rx_bit == 4'd9) && (rxn != 3'd4);
    assign rx_pop     = rx_rd_i && (rxn != 3'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            rxs1   <= 1'b1;
            rxs    <= 1'b1;
            rx_st  <= R_IDLE;
            rx_bit <= 4'd0;
            rx_clk <= 6'd0;
            rx_sh  <= 8'd0;
            rxw    <= 2'd0;
            rxr    <= 2'd0;
            rxn    <= 3'd0;
        end else begin
            rxs1 <= rxd_i;
            rxs  <= rxs1;

            if (rx_st == R_IDLE) begin
                if (!rxs) begin
                    rx_st  <= R_BUSY;
                    rx_clk <= 6'd0;
                    rx_bit <= 4'd0;
                end
            end else begin
                if (rx_clk == 6'd63) begin
                    rx_clk <= 6'd0;
                    rx_bit <= rx_bit + 4'd1;
                end else begin
                    rx_clk <= rx_clk + 6'd1;
                end

                if (rx_clk == 6'd31) begin
                    if (rx_bit == 4'd0) begin
                        if (rxs) rx_st <= R_IDLE;  // false start
                    end else if (rx_bit <= 4'd8) begin
                        rx_sh <= {rxs, rx_sh[7:1]};
                    end else begin
                        rx_st <= R_IDLE;           // stop bit sampled
                    end
                end
            end

            if (rx_push) begin
                rxf[rxw] <= rx_sh;
                rxw      <= rxw + 2'd1;
            end
            if (rx_pop) begin
                rxr <= rxr + 2'd1;
            end

            case ({rx_push, rx_pop})
                2'b10:   rxn <= rxn + 3'd1;
                2'b01:   rxn <= rxn - 3'd1;
                default: rxn <= rxn;
            endcase
        end
    end

endmodule
