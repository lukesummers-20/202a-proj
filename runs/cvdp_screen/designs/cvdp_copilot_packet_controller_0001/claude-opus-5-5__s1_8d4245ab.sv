module packet_controller (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx_valid_i,
    input  wire [7:0] rx_data_8_i,
    input  wire       tx_done_tick_i,
    output reg        tx_start_o,
    output reg  [7:0] tx_data_8_o
);

    // State encoding
    localparam [2:0] S_IDLE            = 3'd0,
                     S_GOT_8_BYTES     = 3'd1,
                     S_RECV_CHECKSUM   = 3'd2,
                     S_BUILD_RESPONSE  = 3'd3,
                     S_SEND_FIRST_BYTE = 3'd4,
                     S_RESPONSE_READY  = 3'd5;

    reg [2:0]  state;
    reg [63:0] rx_buffer;
    reg [3:0]  byte_cnt;
    reg [7:0]  checksum_sum;
    reg [39:0] tx_buffer;
    reg [2:0]  tx_idx;

    // Packet fields (first received byte is MSB)
    wire [15:0] header = rx_buffer[63:48];
    wire [15:0] num1   = rx_buffer[47:32];
    wire [15:0] num2   = rx_buffer[31:16];
    wire [7:0]  opcode = rx_buffer[15:8];

    wire [7:0] byte_sum = rx_buffer[63:56] + rx_buffer[55:48] +
                          rx_buffer[47:40] + rx_buffer[39:32] +
                          rx_buffer[31:24] + rx_buffer[23:16] +
                          rx_buffer[15:8]  + rx_buffer[7:0];

    reg  [15:0] result;
    always @(*) begin
        case (opcode)
            8'h00:   result = num1 + num2;
            8'h01:   result = num1 - num2;
            default: result = 16'h0000;
        endcase
    end

    wire [7:0] resp_sum = 8'hAB + 8'hCD + result[15:8] + result[7:0];
    wire [7:0] resp_chk = 8'h00 - resp_sum;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state        <= S_IDLE;
            rx_buffer    <= 64'd0;
            byte_cnt     <= 4'd0;
            checksum_sum <= 8'd0;
            tx_buffer    <= 40'd0;
            tx_idx       <= 3'd0;
            tx_start_o   <= 1'b0;
            tx_data_8_o  <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx_start_o <= 1'b0;
                    if (byte_cnt == 4'd8) begin
                        byte_cnt <= 4'd0;
                        state    <= S_GOT_8_BYTES;
                    end else if (rx_valid_i) begin
                        rx_buffer <= {rx_buffer[55:0], rx_data_8_i};
                        byte_cnt  <= byte_cnt + 4'd1;
                    end
                end

                S_GOT_8_BYTES: begin
                    checksum_sum <= byte_sum;
                    if (header == 16'hBACD)
                        state <= S_RECV_CHECKSUM;
                    else
                        state <= S_IDLE;
                end

                S_RECV_CHECKSUM: begin
                    if (checksum_sum == 8'h00)
                        state <= S_BUILD_RESPONSE;
                    else
                        state <= S_IDLE;
                end

                S_BUILD_RESPONSE: begin
                    tx_buffer <= {8'hAB, 8'hCD, result[15:8], result[7:0], resp_chk};
                    tx_idx    <= 3'd0;
                    state     <= S_SEND_FIRST_BYTE;
                end

                S_SEND_FIRST_BYTE: begin
                    tx_data_8_o <= tx_buffer[39:32];
                    tx_start_o  <= 1'b1;
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                S_RESPONSE_READY: begin
                    tx_start_o <= 1'b1;
                    if (tx_done_tick_i) begin
                        if (tx_idx == 3'd5) begin
                            tx_start_o <= 1'b0;
                            tx_idx     <= 3'd0;
                            state      <= S_IDLE;
                        end else begin
                            case (tx_idx)
                                3'd1: tx_data_8_o <= tx_buffer[31:24];
                                3'd2: tx_data_8_o <= tx_buffer[23:16];
                                3'd3: tx_data_8_o <= tx_buffer[15:8];
                                3'd4: tx_data_8_o <= tx_buffer[7:0];
                                default: tx_data_8_o <= tx_data_8_o;
                            endcase
                            tx_idx <= tx_idx + 3'd1;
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
