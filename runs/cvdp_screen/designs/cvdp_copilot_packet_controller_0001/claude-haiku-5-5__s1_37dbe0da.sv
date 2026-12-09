module packet_controller (
    input  wire       clk,
    input  wire       rst,            // active-high asynchronous reset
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

    // ------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------
    reg [2:0]  state;
    reg [2:0]  rx_cnt;     // counts received bytes in S_IDLE (0..7)
    reg [2:0]  tx_idx;     // index of next response byte (1..5)
    reg [63:0] rx_buf;     // 8-byte receive buffer, byte0 in [63:56]
    reg [39:0] tx_buf;     // 5-byte response, byte0 in [39:32]

    // ------------------------------------------------------------------
    // Received packet fields
    // ------------------------------------------------------------------
    wire [15:0] rx_header = rx_buf[63:48];
    wire [15:0] num1      = rx_buf[47:32];
    wire [15:0] num2      = rx_buf[31:16];
    wire [7:0]  opcode    = rx_buf[15:8];
    // rx_checksum field is rx_buf[7:0]; validity is checked via byte sum

    // Sum of all 8 received bytes (mod 256); valid packet => 0
    function [7:0] byte_sum8;
        input [63:0] d;
        integer i;
        reg [7:0] s;
        begin
            s = 8'd0;
            for (i = 0; i < 8; i = i + 1)
                s = s + d[i*8 +: 8];
            byte_sum8 = s;
        end
    endfunction

    wire [7:0] rx_sum = byte_sum8(rx_buf);

    // ------------------------------------------------------------------
    // Response computation
    // ------------------------------------------------------------------
    wire [15:0] result_w = (opcode == 8'h00) ? (num1 + num2) :
                           (opcode == 8'h01) ? (num1 - num2) :
                                               16'h0000;

    // Checksum chosen so that the 5-byte response sums to 0 (mod 256)
    wire [7:0] resp_sum  = 8'hAB + 8'hCD + result_w[15:8] + result_w[7:0];
    wire [7:0] resp_csum = 8'h00 - resp_sum;

    // ------------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------------
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state       <= S_IDLE;
            rx_cnt      <= 3'd0;
            tx_idx      <= 3'd0;
            rx_buf      <= 64'd0;
            tx_buf      <= 40'd0;
            tx_start_o  <= 1'b0;
            tx_data_8_o <= 8'd0;
        end else begin
            // tx_start_o is a single-cycle strobe per transmitted byte
            tx_start_o <= 1'b0;

            case (state)
                // Accumulate 8 bytes into the receive buffer
                S_IDLE: begin
                    if (rx_valid_i) begin
                        rx_buf <= {rx_buf[55:0], rx_data_8_i};
                        if (rx_cnt == 3'd7) begin
                            rx_cnt <= 3'd0;
                            state  <= S_GOT_8_BYTES;
                        end else begin
                            rx_cnt <= rx_cnt + 3'd1;
                        end
                    end
                end

                // Header check
                S_GOT_8_BYTES: begin
                    if (rx_header != RX_HEADER)
                        state <= S_IDLE;          // invalid header
                    else
                        state <= S_RECV_CHECKSUM;
                end

                // Checksum validation
                S_RECV_CHECKSUM: begin
                    if (rx_sum == 8'd0)
                        state <= S_BUILD_RESPONSE;
                    else
                        state <= S_IDLE;          // checksum mismatch
                end

                // Build the 5-byte response packet
                S_BUILD_RESPONSE: begin
                    tx_buf <= {TX_HEADER, result_w, resp_csum};
                    state  <= S_SEND_FIRST_BYTE;
                end

                // Launch first response byte
                S_SEND_FIRST_BYTE: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= tx_buf[39:32];
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                // Send remaining bytes, advancing on each tx_done_tick_i
                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx == 3'd5) begin
                            state <= S_IDLE;      // all 5 bytes sent
                        end else begin
                            tx_start_o  <= 1'b1;
                            tx_data_8_o <= tx_buf[39 - 8*tx_idx -: 8];
                            tx_idx      <= tx_idx + 3'd1;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
