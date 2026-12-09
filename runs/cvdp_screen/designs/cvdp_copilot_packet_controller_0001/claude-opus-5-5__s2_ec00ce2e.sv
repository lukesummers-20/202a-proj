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
    reg [3:0]  rx_count;
    reg [7:0]  checksum_acc;
    reg [39:0] tx_buffer;
    reg [2:0]  tx_index;

    // Field extraction (first received byte is MSB)
    wire [15:0] header   = rx_buffer[63:48];
    wire [15:0] num1     = rx_buffer[47:32];
    wire [15:0] num2     = rx_buffer[31:16];
    wire [7:0]  opcode   = rx_buffer[15:8];
    wire [7:0]  rx_csum  = rx_buffer[7:0];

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

    wire [7:0] tx_csum = 8'h00 - (8'hAB + 8'hCD + result[15:8] + result[7:0]);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state        <= S_IDLE;
            rx_buffer    <= 64'd0;
            rx_count     <= 4'd0;
            checksum_acc <= 8'd0;
            tx_buffer    <= 40'd0;
            tx_index     <= 3'd0;
            tx_start_o   <= 1'b0;
            tx_data_8_o  <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx_start_o <= 1'b0;
                    tx_index   <= 3'd0;
                    if (rx_valid_i) begin
                        rx_buffer <= {rx_buffer[55:0], rx_data_8_i};
                        if (rx_count == 4'd7) begin
                            rx_count <= 4'd0;
                            state    <= S_GOT_8_BYTES;
                        end else begin
                            rx_count <= rx_count + 4'd1;
                        end
                    end
                end

                S_GOT_8_BYTES: begin
                    if (header == 16'hBACD) begin
                        checksum_acc <= byte_sum;
                        state        <= S_RECV_CHECKSUM;
                    end else begin
                        state <= S_IDLE;
                    end
                end

                S_RECV_CHECKSUM: begin
                    if (checksum_acc == 8'd0)
                        state <= S_BUILD_RESPONSE;
                    else
                        state <= S_IDLE;
                end

                S_BUILD_RESPONSE: begin
                    tx_buffer <= {16'hABCD, result, tx_csum};
                    state     <= S_SEND_FIRST_BYTE;
                end

                S_SEND_FIRST_BYTE: begin
                    tx_data_8_o <= tx_buffer[39:32];
                    tx_start_o  <= 1'b1;
                    tx_index    <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_index == 3'd5) begin
                            tx_start_o <= 1'b0;
                            tx_index   <= 3'd0;
                            state      <= S_IDLE;
                        end else begin
                            case (tx_index)
                                3'd1: tx_data_8_o <= tx_buffer[31:24];
                                3'd2: tx_data_8_o <= tx_buffer[23:16];
                                3'd3: tx_data_8_o <= tx_buffer[15:8];
                                3'd4: tx_data_8_o <= tx_buffer[7:0];
                                default: tx_data_8_o <= tx_data_8_o;
                            endcase
                            tx_index   <= tx_index + 3'd1;
                            tx_start_o <= 1'b1;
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
