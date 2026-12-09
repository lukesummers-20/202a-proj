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
    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam BIT_TIME   = 6'd63;   // count down from 63 => 64 clk cycles per bit
    localparam HALF_BIT   = 6'd31;   // 32 cycles (including current) to middle
    localparam FIFO_DEPTH = 4;
    localparam PTR_W      = $clog2(FIFO_DEPTH);

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]               tx_fifo_mem   [FIFO_DEPTH];
    logic [PTR_W-1:0]         tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= '0;
        end else if (tx_wr_i && !tx_full_o) begin
            tx_fifo_mem[tx_wr_ptr] <= tx_data_i;
            tx_wr_ptr <= tx_wr_ptr + 1'b1;
            tx_cnt    <= tx_cnt + 1'b1;
        end
    end

    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {TX_IDLE, TX_BUSY} tx_state_t;
    tx_state_t                 tx_state;
    logic [3:0]                tx_bit_idx;   // 0=start,1..8=data,9=stop
    logic [5:0]                tx_timer;     // counts 0..63
    logic [7:0]                tx_shift_reg;
    logic                     tx_active;    // same as (tx_state==TX_BUSY)

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state     <= TX_IDLE;
            txd_o       <= 1'b1;
            tx_active   <= 1'b0;
            tx_bit_idx  <= 4'd0;
            tx_timer    <= 6'd0;
            tx_shift_reg<=8'd0;
            tx_rd_ptr   <= '0;
            // FIFO count already cleared by reset block above
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    if (!cts_i && (tx_cnt != 0)) begin
                        // start new frame
                        tx_state    <= TX_BUSY;
                        tx_active   <= 1'b1;
                        tx_bit_idx  <= 4'd0;
                        tx_timer    <= 6'd0; // will force immediate output of start bit
                        // pop FIFO
                        tx_shift_reg <= tx_fifo_mem[tx_rd_ptr];
                        tx_rd_ptr    <= tx_rd_ptr + 1'b1;
                        tx_cnt       <= tx_cnt - 1'b1; // remove byte from FIFO
                    end
                end
                TX_BUSY: begin
                    if (tx_timer == 6'd0) begin
                        // output current bit
                        unique case (tx_bit_idx)
                            4'd0:   txd_o <= 1'b0;                     // start
                            4'd1:   txd_o <= tx_shift_reg[0];
                            4'd2:   txd_o <= tx_shift_reg[1];
                            4'd3:   txd_o <= tx_shift_reg[2];
                            4'd4:   txd_o <= tx_shift_reg[3];
                            4'd5:   txd_o <= tx_shift_reg[4];
                            4'd6:   txd_o <= tx_shift_reg[5];
                            4'd7:   txd_o <= tx_shift_reg[6];
                            4'd8:   txd_o <= tx_shift_reg[7];
                            4'd9:   txd_o <= 1'b1;                     // stop
                            default:txd_o <= 1'b1;
                        endcase
                        // advance to next bit or finish
                        if (tx_bit_idx == 4'd9) begin
                            tx_state   <= TX_IDLE;
                            tx_active  <= 1'b0;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                        end
                        tx_timer <= BIT_TIME;
                    end else begin
                        tx_timer <= tx_timer - 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]               rx_fifo_mem   [FIFO_DEPTH];
    logic [PTR_W-1:0]         rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    assign rx_empty_o = (rx_cnt == 0);
    assign rts_o      = (rx_cnt == FIFO_DEPTH);
    assign rx_data_o  = (rx_cnt != 0) ? rx_fifo_mem[rx_rd_ptr] : 8'd0;

    // pop side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_cnt    <= '0;
        end else if (rx_rd_i && (rx_cnt != 0)) begin
            rx_rd_ptr <= rx_rd_ptr + 1'b1;
            rx_cnt    <= rx_cnt - 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Receiver synchronizer and state machine
    // ------------------------------------------------------------
    // metastability synchronizer
    logic rxd_sync_0, rxd_sync_1;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync_0 <= 1'b1;
            rxd_sync_1 <= 1'b1;
        end else begin
            rxd_sync_0 <= rxd_i;
            rxd_sync_1 <= rxd_sync_0;
        end
    end

    // Edge detection (high->low)
    logic start_edge;
    assign start_edge = rxd_sync_1 && !rxd_sync_0;

    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t                 rx_state;
    logic [5:0]                rx_timer;      // counts down
    logic [2:0]                rx_bit_idx;    // 0..7 data bits
    logic [7:0]                rx_shift_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_timer      <= 6'd0;
            rx_bit_idx    <= 3'd0;
            rx_shift_reg  <= 8'd0;
            rx_wr_ptr     <= '0;
            // rx_cnt cleared in reset block above
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        rx_state <= RX_START;
                        rx_timer <= HALF_BIT; // wait half bit to sample middle of start
                    end
                end
                RX_START: begin
                    if (rx_timer == 6'd0) begin
                        // sample start bit (should be 0); ignore value
                        rx_state   <= RX_DATA;
                        rx_timer   <= BIT_TIME;
                        rx_bit_idx <= 3'd0;
                    end else begin
                        rx_timer <= rx_timer - 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_timer == 6'd0) begin
                        // sample data bit
                        rx_shift_reg[rx_bit_idx] <= rxd_sync_0;
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                            rx_timer <= BIT_TIME; // stop bit period
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                            rx_timer   <= BIT_TIME;
                        end
                    end else begin
                        rx_timer <= rx_timer - 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_timer == 6'd0) begin
                        // stop bit sampled (ignored)
                        // push byte into FIFO if not full
                        if (rx_cnt < FIFO_DEPTH) begin
                            rx_fifo_mem[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr <= rx_wr_ptr + 1'b1;
                            rx_cnt    <= rx_cnt + 1'b1;
                        end
                        // return to idle, ready for next start edge
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_timer <= rx_timer - 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end
endmodule
