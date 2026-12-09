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

    localparam [15:0] RX_HEADER = 16'hBACD;
    localparam [15:0] TX_HEADER = 16'hABCD;

    reg [2:0]  state;
    reg [2:0]  rx_cnt;
    reg [7:0]  rx_buf [0:7];
    reg [7:0]  rx_sum;
    reg [7:0]  tx_buf [0:4];
    reg [2:0]  tx_idx;

    // Blocking temporaries (used only inside the clocked block)
    reg [15:0] res;
    reg [7:0]  tmp;
    reg [7:0]  s;
    integer    i;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= S_IDLE;
            rx_cnt     <= 3'd0;
            rx_sum     <= 8'd0;
            tx_idx     <= 3'd0;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'd0;
            for (i = 0; i < 8; i = i + 1)
                rx_buf[i] <= 8'd0;
            for (i = 0; i < 5; i = i + 1)
                tx_buf[i] <= 8'd0;
        end else begin
            case (state)
                // Accumulate 8 bytes of incoming packet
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

                // Check header and compute checksum over all 8 bytes
                S_GOT_8_BYTES: begin
                    if ({rx_buf[0], rx_buf[1]} != RX_HEADER) begin
                        // Unexpected header: error, return to idle
                        state  <= S_IDLE;
                        rx_cnt <= 3'd0;
                    end else begin
                        s = 8'd0;
                        for (i = 0; i < 8; i = i + 1)
                            s = s + rx_buf[i];
                        rx_sum <= s;
                        state  <= S_RECV_CHECKSUM;
                    end
                end

                // Validate checksum (sum of all bytes mod 256 must be zero)
                S_RECV_CHECKSUM: begin
                    if (rx_sum == 8'd0) begin
                        state <= S_BUILD_RESPONSE;
                    end else begin
                        // Checksum failure: discard packet
                        state  <= S_IDLE;
                        rx_cnt <= 3'd0;
                    end
                end

                // Compute result and build 5-byte response packet
                S_BUILD_RESPONSE: begin
                    case (rx_buf[6])
                        8'h00:   res = {rx_buf[2], rx_buf[3]} + {rx_buf[4], rx_buf[5]};
                        8'h01:   res = {rx_buf[2], rx_buf[3]} - {rx_buf[4], rx_buf[5]};
                        default: res = 16'd0;
                    endcase

                    tmp = TX_HEADER[15:8] + TX_HEADER[7:0] + res[15:8] + res[7:0];

                    tx_buf[0] <= TX_HEADER[15:8];
                    tx_buf[1] <= TX_HEADER[7:0];
                    tx_buf[2] <= res[15:8];
                    tx_buf[3] <= res[7:0];
                    tx_buf[4] <= 8'd0 - tmp;   // total sum of 5 bytes ≡ 0 (mod 256)

                    state <= S_SEND_FIRST_BYTE;
                end

                // Start transmission with first byte
                S_SEND_FIRST_BYTE: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= tx_buf[0];
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                // Send remaining bytes, advancing on each tx_done_tick_i
                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx == 3'd5) begin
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
