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
    reg [63:0] rx_buf;
    reg [3:0]  byte_cnt;
    reg [7:0]  sum_reg;
    reg [39:0] tx_buf;
    reg [2:0]  tx_idx;

    // Field extraction (big-endian, first received byte is MSB)
    wire [15:0] header = rx_buf[63:48];
    wire [15:0] num1   = rx_buf[47:32];
    wire [15:0] num2   = rx_buf[31:16];
    wire [7:0]  opcode = rx_buf[15:8];

    // Sum of all 8 received bytes modulo 256
    wire [7:0] rx_sum = rx_buf[63:56] + rx_buf[55:48] + rx_buf[47:40] + rx_buf[39:32] +
                        rx_buf[31:24] + rx_buf[23:16] + rx_buf[15:8]  + rx_buf[7:0];

    // Arithmetic result
    reg [15:0] result;
    always @(*) begin
        case (opcode)
            8'h00:   result = num1 + num2;
            8'h01:   result = num1 - num2;
            default: result = 16'h0000;
        endcase
    end

    // Outgoing checksum so that sum of all 5 bytes == 0 (mod 256)
    wire [7:0] tx_partial  = 8'hAB + 8'hCD + result[15:8] + result[7:0];
    wire [7:0] tx_checksum = (~tx_partial) + 8'd1;

    // Byte selector for transmit buffer
    reg [7:0] tx_byte_sel;
    always @(*) begin
        case (tx_idx)
            3'd0:    tx_byte_sel = tx_buf[39:32];
            3'd1:    tx_byte_sel = tx_buf[31:24];
            3'd2:    tx_byte_sel = tx_buf[23:16];
            3'd3:    tx_byte_sel = tx_buf[15:8];
            3'd4:    tx_byte_sel = tx_buf[7:0];
            default: tx_byte_sel = 8'h00;
        endcase
    end

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state       <= S_IDLE;
            rx_buf      <= 64'd0;
            byte_cnt    <= 4'd0;
            sum_reg     <= 8'd0;
            tx_buf      <= 40'd0;
            tx_idx      <= 3'd0;
            tx_start_o  <= 1'b0;
            tx_data_8_o <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx_start_o <= 1'b0;
                    if (rx_valid_i) begin
                        rx_buf <= {rx_buf[55:0], rx_data_8_i};
                        if (byte_cnt == 4'd7) begin
                            byte_cnt <= 4'd0;
                            state    <= S_GOT_8_BYTES;
                        end else begin
                            byte_cnt <= byte_cnt + 4'd1;
                        end
                    end
                end

                S_GOT_8_BYTES: begin
                    if (header != 16'hBACD) begin
                        state <= S_IDLE;
                    end else begin
                        sum_reg <= rx_sum;
                        state   <= S_RECV_CHECKSUM;
                    end
                end

                S_RECV_CHECKSUM: begin
                    if (sum_reg == 8'h00)
                        state <= S_BUILD_RESPONSE;
                    else
                        state <= S_IDLE;
                end

                S_BUILD_RESPONSE: begin
                    tx_buf <= {8'hAB, 8'hCD, result[15:8], result[7:0], tx_checksum};
                    tx_idx <= 3'd0;
                    state  <= S_SEND_FIRST_BYTE;
                end

                S_SEND_FIRST_BYTE: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= tx_buf[39:32];
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx >= 3'd5) begin
                            tx_start_o <= 1'b0;
                            tx_idx     <= 3'd0;
                            state      <= S_IDLE;
                        end else begin
                            tx_start_o  <= 1'b1;
                            tx_data_8_o <= tx_byte_sel;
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
