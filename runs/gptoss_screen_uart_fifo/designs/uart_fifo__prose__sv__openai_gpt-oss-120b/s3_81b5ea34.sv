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
    //====================================================================
    // Parameters
    //====================================================================
    localparam FIFO_DEPTH = 4;
    localparam PTR_W      = $clog2(FIFO_DEPTH);

    //====================================================================
    // Transmit FIFO
    //====================================================================
    logic [7:0]                 tx_fifo   [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0]            tx_wr_ptr, tx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] tx_cnt; // 0..4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= '0;
        end else begin
            if (tx_wr_i && (tx_cnt < FIFO_DEPTH)) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr           <= tx_wr_ptr + 1'b1;
                tx_cnt              <= tx_cnt + 1'b1;
            end
        end
    end

    assign tx_full_o = (tx_cnt == FIFO_DEPTH);

    //====================================================================
    // Receive FIFO
    //====================================================================
    logic [7:0]                 rx_fifo   [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0]            rx_wr_ptr, rx_rd_ptr;
    logic [$clog2(FIFO_DEPTH+1)-1:0] rx_cnt; // 0..4

    // Host read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_cnt    <= '0;
        end else begin
            if (rx_rd_i && (rx_cnt != 0)) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // Output signals
    assign rx_data_o  = (rx_cnt != 0) ? rx_fifo[rx_rd_ptr] : 8'd0;
    assign rx_empty_o = (rx_cnt == 0);

    // rts_o may be delayed up to 4 cycles – simple registered version is fine
    always_ff @(posedge clk) begin
        if (rst) rts_o <= 1'b0;
        else    rts_o <= (rx_cnt == FIFO_DEPTH);
    end

    //====================================================================
    // Transmit state machine
    //====================================================================
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t    tx_state;
    logic [5:0]   tx_baud_cnt; // 0..63
    logic [2:0]   tx_bit_cnt;  // 0..7
    logic [7:0]   tx_shift;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state     <= TX_IDLE;
            tx_baud_cnt  <= 6'd0;
            tx_bit_cnt   <= 3'd0;
            tx_shift     <= 8'd0;
            tx_rd_ptr    <= '0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    tx_baud_cnt <= 6'd0;
                    tx_bit_cnt  <= 3'd0;
                    if ((tx_cnt != 0) && (cts_i == 1'b0)) begin
                        // start new frame
                        tx_shift   <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr  <= tx_rd_ptr + 1'b1;
                        tx_cnt     <= tx_cnt - 1'b1;
                        tx_state   <= TX_START;
                    end
                end
                TX_START: begin
                    if (tx_baud_cnt == 6'd63) begin
                        tx_baud_cnt <= 6'd0;
                        tx_state    <= TX_DATA;
                        tx_bit_cnt  <= 3'd0;
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 1'b1;
                    end
                end
                TX_DATA: begin
                    if (tx_baud_cnt == 6'd63) begin
                        tx_baud_cnt <= 6'd0;
                        if (tx_bit_cnt == 3'd7) begin
                            tx_state <= TX_STOP;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                            // shift to get next LSB
                            tx_shift   <= {1'b0, tx_shift[7:1]};
                        end
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 1'b1;
                    end
                end
                TX_STOP: begin
                    if (tx_baud_cnt == 6'd63) begin
                        tx_baud_cnt <= 6'd0;
                        tx_state    <= TX_IDLE;
                    end else begin
                        tx_baud_cnt <= tx_baud_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // Transmit line driver
    always_comb begin
        unique case (tx_state)
            TX_IDLE : txd_o = 1'b1;
            TX_START: txd_o = 1'b0;
            TX_DATA : txd_o = tx_shift[0];
            TX_STOP : txd_o = 1'b1;
            default : txd_o = 1'b1;
        endcase
    end

    //====================================================================
    // Receive state machine
    //====================================================================
    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP,
        RX_DONE
    } rx_state_t;

    rx_state_t   rx_state;
    logic [5:0]  rx_baud_cnt; // 0..63
    logic [2:0]  rx_bit_cnt;  // 0..7
    logic [7:0]  rx_shift;

    // Synchronize rxd_i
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

    // Detect falling edge (start bit)
    logic rxd_prev;
    always_ff @(posedge clk) begin
        if (rst)
            rxd_prev <= 1'b1;
        else
            rxd_prev <= rxd_sync_1;
    end

    wire start_edge = (rxd_prev && !rxd_sync_1);

    // Receiver FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_IDLE;
            rx_baud_cnt <= 6'd0;
            rx_bit_cnt  <= 3'd0;
            rx_shift    <= 8'd0;
            rx_wr_ptr   <= '0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (start_edge) begin
                        rx_state    <= RX_START;
                        rx_baud_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_baud_cnt == 6'd63) begin
                        rx_state    <= RX_DATA;
                        rx_baud_cnt <= 6'd0;
                        rx_bit_cnt  <= 3'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_baud_cnt == 6'd63) begin
                        // sample data bit at end of bit period
                        rx_shift[rx_bit_cnt] <= rxd_sync_1;
                        if (rx_bit_cnt == 3'd7) begin
                            rx_state    <= RX_STOP;
                        end else begin
                            rx_bit_cnt  <= rx_bit_cnt + 1'b1;
                        end
                        rx_baud_cnt <= 6'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_baud_cnt == 6'd63) begin
                        rx_state    <= RX_DONE;
                        rx_baud_cnt <= 6'd0;
                    end else begin
                        rx_baud_cnt <= rx_baud_cnt + 1'b1;
                    end
                end
                RX_DONE: begin
                    // write to FIFO if not full
                    if (rx_cnt < FIFO_DEPTH) begin
                        rx_fifo[rx_wr_ptr] <= rx_shift;
                        rx_wr_ptr          <= rx_wr_ptr + 1'b1;
                        rx_cnt              <= rx_cnt + 1'b1;
                    end
                    // regardless, go back to idle to look for next start bit
                    rx_state <= RX_IDLE;
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
