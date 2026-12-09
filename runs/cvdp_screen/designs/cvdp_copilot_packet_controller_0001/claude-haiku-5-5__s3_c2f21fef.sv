module packet_controller (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx_valid_i,
    input  wire [7:0] rx_data_8_i,
    input  wire       tx_done_tick_i,
    output reg        tx_start_o,
    output reg  [7:0] tx_data_8_o
);

    // FSM state encoding
    localparam [2:0] S_IDLE            = 3'd0,
                     S_GOT_8_BYTES     = 3'd1,
                     S_RECV_CHECKSUM   = 3'd2,
                     S_BUILD_RESPONSE  = 3'd3,
                     S_SEND_FIRST_BYTE = 3'd4,
                     S_RESPONSE_READY  = 3'd5;

    localparam [7:0] RX_HDR_HI = 8'hBA;
    localparam [7:0] RX_HDR_LO = 8'hCD;
    localparam [7:0] TX_HDR_HI = 8'hAB;
    localparam [7:0] TX_HDR_LO = 8'hCD;

    reg [2:0] state;
    reg [2:0] rx_cnt;
    reg [7:0] rx_buf [0:7];
    reg [7:0] rx_sum;

    reg [7:0] tx_buf [0:4];
    reg [2:0] tx_idx;

    // Request decode
    wire [15:0] num1   = {rx_buf[2], rx_buf[3]};
    wire [15:0] num2   = {rx_buf[4], rx_buf[5]};
    wire [7:0]  opcode = rx_buf[6];

    reg [15:0] result;
    always @(*) begin
        case (opcode)
            8'h00:   result = num1 + num2;
            8'h01:   result = num1 - num2;
            default: result = 16'h0000;
        endcase
    end

    // Response checksum: all 5 response bytes sum to 0 modulo 256
    wire [7:0] resp_sum = TX_HDR_HI + TX_HDR_LO + result[15:8] + result[7:0];
    wire [7:0] resp_chk = 8'd0 - resp_sum;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= S_IDLE;
            rx_cnt     <= 3'd0;
            rx_sum     <= 8'd0;
            tx_idx     <= 3'd0;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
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

                S_GOT_8_BYTES: begin
                    if (rx_buf[0] != RX_HDR_HI || rx_buf[1] != RX_HDR_LO) begin
                        // Unexpected header: discard packet
                        state <= S_IDLE;
                    end else begin
                        rx_sum <= rx_buf[0] + rx_buf[1] + rx_buf[2] + rx_buf[3] +
                                  rx_buf[4] + rx_buf[5] + rx_buf[6] + rx_buf[7];
                        state  <= S_RECV_CHECKSUM;
                    end
                end

                S_RECV_CHECKSUM: begin
                    if (rx_sum == 8'd0)
                        state <= S_BUILD_RESPONSE;
                    else
                        state <= S_IDLE;   // checksum failure
                end

                S_BUILD_RESPONSE: begin
                    tx_buf[0] <= TX_HDR_HI;
                    tx_buf[1] <= TX_HDR_LO;
                    tx_buf[2] <= result[15:8];
                    tx_buf[3] <= result[7:0];
                    tx_buf[4] <= resp_chk;
                    tx_idx    <= 3'd0;
                    state     <= S_SEND_FIRST_BYTE;
                end

                S_SEND_FIRST_BYTE: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= tx_buf[0];
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx == 3'd5) begin
                            // Last byte of the 5-byte response has completed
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
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
