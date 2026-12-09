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
    localparam int FIFO_DEPTH = 4;
    localparam int PTR_W      = 2; // log2(FIFO_DEPTH)

    // ------------------------------------------------------------
    // Transmit FIFO
    // ------------------------------------------------------------
    logic [7:0]               tx_fifo   [FIFO_DEPTH];
    logic [PTR_W-1:0]         tx_wr_ptr;
    logic [PTR_W-1:0]         tx_rd_ptr;
    logic [2:0]               tx_cnt;          // 0..4

    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr <= '0;
            tx_cnt    <= 3'd0;
        end else begin
            if (tx_wr_i && !tx_full_o) begin
                tx_fifo[tx_wr_ptr] <= tx_data_i;
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
                tx_cnt    <= tx_cnt + 1'b1;
            end
        end
    end

    assign tx_full_o = (tx_cnt == 3'd4);

    // ------------------------------------------------------------
    // Transmit state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t                tx_state;
    logic [5:0]               tx_clk_cnt;   // 0..63
    logic [2:0]               tx_bit_cnt;   // data bit index 0..7
    logic [7:0]               tx_shift_reg;

    // default assignments
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state      <= TX_IDLE;
            tx_clk_cnt    <= 6'd0;
            tx_bit_cnt    <= 3'd0;
            tx_shift_reg <= 8'd0;
            tx_rd_ptr     <= '0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    if ((tx_cnt != 3'd0) && (cts_i == 1'b0)) begin
                        // start a new frame
                        tx_state      <= TX_START;
                        tx_clk_cnt    <= 6'd0;
                        // pop FIFO
                        tx_shift_reg  <= tx_fifo[tx_rd_ptr];
                        tx_rd_ptr     <= tx_rd_ptr + 1'b1;
                        tx_cnt        <= tx_cnt - 1'b1;
                    end
                end
                TX_START,
                TX_DATA,
                TX_STOP: begin
                    if (tx_clk_cnt == 6'd63) begin
                        tx_clk_cnt <= 6'd0;
                        case (tx_state)
                            TX_START: begin
                                tx_state   <= TX_DATA;
                                tx_bit_cnt <= 3'd0;
                            end
                            TX_DATA: begin
                                if (tx_bit_cnt == 3'd7) begin
                                    tx_state <= TX_STOP;
                                end else begin
                                    tx_bit_cnt <= tx_bit_cnt + 1'b1;
                                end
                            end
                            TX_STOP: begin
                                tx_state <= TX_IDLE;
                            end
                        endcase
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    // Output driver
    always_comb begin
        unique case (tx_state)
            TX_IDLE:  txd_o = 1'b1;
            TX_START: txd_o = 1'b0;
            TX_DATA:  txd_o = tx_shift_reg[tx_bit_cnt];
            TX_STOP:  txd_o = 1'b1;
            default:  txd_o = 1'b1;
        endcase
    end

    // ------------------------------------------------------------
    // Receive synchronizer
    // ------------------------------------------------------------
    logic rxd_sync0, rxd_sync1;
    always_ff @(posedge clk) begin
        if (rst) begin
            rxd_sync0 <= 1'b1;
            rxd_sync1 <= 1'b1;
        end else begin
            rxd_sync0 <= rxd_i;
            rxd_sync1 <= rxd_sync0;
        end
    end

    // ------------------------------------------------------------
    // Receive FIFO
    // ------------------------------------------------------------
    logic [7:0]               rx_fifo   [FIFO_DEPTH];
    logic [PTR_W-1:0]         rx_wr_ptr;
    logic [PTR_W-1:0]         rx_rd_ptr;
    logic [2:0]               rx_cnt;          // 0..4

    assign rx_empty_o = (rx_cnt == 3'd0);
    assign rts_o       = (rx_cnt == 3'd4);

    // Read side
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_rd_ptr <= '0;
            rx_cnt    <= 3'd0;
        end else begin
            if (rx_rd_i && !rx_empty_o) begin
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
                rx_cnt    <= rx_cnt - 1'b1;
            end
        end
    end

    // Output data (oldest entry)
    always_comb begin
        if (rx_empty_o)
            rx_data_o = 8'hxx;
        else
            rx_data_o = rx_fifo[rx_rd_ptr];
    end

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    rx_state_t                rx_state;
    logic [5:0]               rx_clk_cnt;    // 0..63
    logic [2:0]               rx_bit_cnt;    // 0..7
    logic [7:0]               rx_shift_reg;
    logic                     falling_edge;

    assign falling_edge = rxd_sync0 && !rxd_sync1;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state      <= RX_IDLE;
            rx_clk_cnt    <= 6'd0;
            rx_bit_cnt    <= 3'd0;
            rx_shift_reg  <= 8'd0;
            rx_wr_ptr     <= '0;
            rx_cnt        <= 3'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (falling_edge) begin
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 6'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == 6'd63) begin
                        rx_clk_cnt <= 6'd0;
                        rx_state   <= RX_DATA;
                        rx_bit_cnt <= 3'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == 6'd63) begin
                        rx_clk_cnt <= 6'd0;
                        // sample data bit
                        rx_shift_reg[rx_bit_cnt] <= rxd_sync1;
                        if (rx_bit_cnt == 3'd7) begin
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_cnt <= rx_bit_cnt + 1'b1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == 6'd63) begin
                        // whole frame received, push to FIFO if space
                        if (rx_cnt != 3'd4) begin
                            rx_fifo[rx_wr_ptr] <= rx_shift_reg;
                            rx_wr_ptr           <= rx_wr_ptr + 1'b1;
                            rx_cnt              <= rx_cnt + 1'b1;
                        end
                        // return to idle
                        rx_state   <= RX_IDLE;
                        rx_clk_cnt <= 6'd0;
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

endmodule
