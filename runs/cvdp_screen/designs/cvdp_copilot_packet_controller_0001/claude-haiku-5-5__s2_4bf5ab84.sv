module packet_controller (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx_valid_i,
    input  wire [7:0] rx_data_8_i,
    input  wire       tx_done_tick_i,
    output reg        tx_start_o,
    output reg  [7:0] tx_data_8_o
);

    // ------------------------------------------------------------------
    // State encoding
    // ------------------------------------------------------------------
    localparam [2:0] S_IDLE            = 3'd0,
                     S_GOT_8_BYTES     = 3'd1,
                     S_RECV_CHECKSUM   = 3'd2,
                     S_BUILD_RESPONSE  = 3'd3,
                     S_SEND_FIRST_BYTE = 3'd4,
                     S_RESPONSE_READY  = 3'd5;

    localparam [15:0] RX_HEADER = 16'hBACD;
    localparam [15:0] TX_HEADER = 16'hABCD;
    localparam [7:0]  OP_ADD    = 8'h00;
    localparam [7:0]  OP_SUB    = 8'h01;

    // ------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------
    reg [2:0] state;
    reg [2:0] rx_cnt;              // index into rx_buf (0..7)
    reg [7:0] rx_buf [0:7];        // received packet bytes
    reg [7:0] chk_sum;             // accumulated sum of received bytes
    reg [7:0] tx_buf [0:4];        // response packet bytes
    reg [2:0] tx_idx;              // next byte index to present (0..5)

    // ------------------------------------------------------------------
    // Combinational helpers
    // ------------------------------------------------------------------
    wire [15:0] num1   = {rx_buf[2], rx_buf[3]};
    wire [15:0] num2   = {rx_buf[4], rx_buf[5]};
    wire [7:0]  opcode = rx_buf[6];

    wire [15:0] result = (opcode == OP_ADD) ? (num1 + num2) :
                         (opcode == OP_SUB) ? (num1 - num2) :
                                              16'd0;

    // Response checksum: total of all 5 response bytes must be 0 mod 256
    wire [7:0] resp_partial = 8'hAB + 8'hCD + result[15:8] + result[7:0];
    wire [7:0] resp_chk     = 8'd0 - resp_partial;

    wire [15:0] rx_header = {rx_buf[0], rx_buf[1]};

    // ------------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------------
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state       <= S_IDLE;
            rx_cnt      <= 3'd0;
            chk_sum     <= 8'd0;
            tx_idx      <= 3'd0;
            tx_start_o  <= 1'b0;
            tx_data_8_o <= 8'd0;
        end else begin
            case (state)
                // ----------------------------------------------------------
                // Accumulate 8 bytes of incoming packet
                // ----------------------------------------------------------
                S_IDLE: begin
                    tx_start_o <= 1'b0;
                    if (rx_valid_i) begin
                        rx_buf[rx_cnt] <= rx_data_8_i;
                        if (rx_cnt == 3'd7) begin
                            rx_cnt <= 3'd0;
                            state  <= S_GOT_8_BYTES;
                        end else begin
                            rx_cnt <= rx_cnt + 3'd1;
                        end
                    end
                end

                // ----------------------------------------------------------
                // Check header and compute checksum over all 8 bytes
                // ----------------------------------------------------------
                S_GOT_8_BYTES: begin
                    if (rx_header != RX_HEADER) begin
                        // Unexpected header: discard packet
                        state <= S_IDLE;
                    end else begin
                        chk_sum <= rx_buf[0] + rx_buf[1] + rx_buf[2] + rx_buf[3] +
                                   rx_buf[4] + rx_buf[5] + rx_buf[6] + rx_buf[7];
                        state   <= S_RECV_CHECKSUM;
                    end
                end

                // ----------------------------------------------------------
                // Validate checksum (sum of all bytes mod 256 must be 0)
                // ----------------------------------------------------------
                S_RECV_CHECKSUM: begin
                    if (chk_sum == 8'd0)
                        state <= S_BUILD_RESPONSE;
                    else
                        state <= S_IDLE;
                end

                // ----------------------------------------------------------
                // Prepare outgoing 5-byte response packet
                // ----------------------------------------------------------
                S_BUILD_RESPONSE: begin
                    tx_buf[0] <= TX_HEADER[15:8];
                    tx_buf[1] <= TX_HEADER[7:0];
                    tx_buf[2] <= result[15:8];
                    tx_buf[3] <= result[7:0];
                    tx_buf[4] <= resp_chk;
                    state     <= S_SEND_FIRST_BYTE;
                end

                // ----------------------------------------------------------
                // Start transmission with first byte
                // ----------------------------------------------------------
                S_SEND_FIRST_BYTE: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= tx_buf[0];
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                // ----------------------------------------------------------
                // Send remaining bytes, advanced by tx_done_tick_i
                // ----------------------------------------------------------
                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx == 3'd5) begin
                            // All 5 bytes transmitted
                            tx_start_o <= 1'b0;
                            tx_idx     <= 3'd0;
                            state      <= S_IDLE;
                        end else begin
                            tx_data_8_o <= tx_buf[tx_idx];
                            tx_idx      <= tx_idx + 3'd1;
                        end
                    end
                end

                default: begin
                    state      <= S_IDLE;
                    tx_start_o <= 1'b0;
                end
            endcase
        end
    end

endmodule
