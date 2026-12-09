// -----------------------------------------------------------------------------
// Module: packet_controller
// Description: Receives 8-byte request packets, validates header and checksum,
//              computes a 16-bit add/subtract result, and transmits a 5-byte
//              response packet byte-by-byte using tx_done_tick_i handshaking.
//
// Request packet (8 bytes, big-endian fields):
//   [0] [1] : Header  = 0xBA 0xCD
//   [2] [3] : num1    (16-bit)
//   [4] [5] : num2    (16-bit)
//   [6]     : opcode  (0x00 = add, 0x01 = sub, other = 0)
//   [7]     : checksum (sum of all 8 bytes mod 256 must be 0)
//
// Response packet (5 bytes):
//   [0] [1] : Header  = 0xAB 0xCD
//   [2] [3] : result  (16-bit)
//   [4]     : checksum (sum of all 5 bytes mod 256 must be 0)
//
// tx_start_o is a one-cycle pulse that launches each response byte presented
// on tx_data_8_o. The next byte is launched after tx_done_tick_i is observed.
// -----------------------------------------------------------------------------
module packet_controller (
    input  wire       clk,
    input  wire       rst,            // active-high asynchronous reset
    input  wire       rx_valid_i,
    input  wire [7:0] rx_data_8_i,
    input  wire       tx_done_tick_i,
    output reg        tx_start_o,
    output reg  [7:0] tx_data_8_o
);

    // -------------------------------------------------------------------------
    // Constants
    // -------------------------------------------------------------------------
    localparam [7:0] RX_HDR_HI = 8'hBA;
    localparam [7:0] RX_HDR_LO = 8'hCD;
    localparam [7:0] TX_HDR_HI = 8'hAB;
    localparam [7:0] TX_HDR_LO = 8'hCD;

    localparam [7:0] OP_ADD    = 8'h00;
    localparam [7:0] OP_SUB    = 8'h01;

    localparam [2:0] RX_LEN    = 3'd7;  // index of last received byte
    localparam [2:0] TX_LEN    = 3'd5;  // number of response bytes

    // -------------------------------------------------------------------------
    // FSM state encoding
    // -------------------------------------------------------------------------
    localparam [2:0] S_IDLE            = 3'd0;
    localparam [2:0] S_GOT_8_BYTES     = 3'd1;
    localparam [2:0] S_RECV_CHECKSUM   = 3'd2;
    localparam [2:0] S_BUILD_RESPONSE  = 3'd3;
    localparam [2:0] S_SEND_FIRST_BYTE = 3'd4;
    localparam [2:0] S_RESPONSE_READY  = 3'd5;

    // -------------------------------------------------------------------------
    // Internal registers
    // -------------------------------------------------------------------------
    reg [2:0] state;
    reg [2:0] rx_cnt;
    reg [7:0] rx_buf [0:7];
    reg [7:0] chk_sum;       // checksum accumulator for received packet
    reg [15:0] res_r;        // registered arithmetic result
    reg [7:0] tx_buf [0:4];
    reg [2:0] tx_idx;

    // -------------------------------------------------------------------------
    // Combinational helpers
    // -------------------------------------------------------------------------
    wire [15:0] num1 = {rx_buf[2], rx_buf[3]};
    wire [15:0] num2 = {rx_buf[4], rx_buf[5]};
    wire [7:0]  opcode = rx_buf[6];

    wire [15:0] result_c = (opcode == OP_ADD) ? (num1 + num2) :
                           (opcode == OP_SUB) ? (num1 - num2) :
                           16'd0;

    // Sum of all 8 received bytes (mod 256)
    wire [7:0] rx_sum_c = rx_buf[0] + rx_buf[1] + rx_buf[2] + rx_buf[3] +
                          rx_buf[4] + rx_buf[5] + rx_buf[6] + rx_buf[7];

    wire header_ok_c = (rx_buf[0] == RX_HDR_HI) && (rx_buf[1] == RX_HDR_LO);

    // Response checksum: makes the 5-byte response sum to 0 mod 256
    wire [7:0] tx_partial_sum_c = TX_HDR_HI + TX_HDR_LO + res_r[15:8] + res_r[7:0];
    wire [7:0] tx_checksum_c    = 8'd0 - tx_partial_sum_c;

    // -------------------------------------------------------------------------
    // Sequential FSM
    // -------------------------------------------------------------------------
    integer i;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= S_IDLE;
            rx_cnt     <= 3'd0;
            chk_sum    <= 8'd0;
            res_r      <= 16'd0;
            tx_idx     <= 3'd0;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'd0;
            for (i = 0; i < 8; i = i + 1)
                rx_buf[i] <= 8'd0;
            for (i = 0; i < 5; i = i + 1)
                tx_buf[i] <= 8'd0;
        end else begin
            // Default: start pulse is a single-cycle strobe
            tx_start_o <= 1'b0;

            case (state)
                // -------------------------------------------------------------
                // Accumulate 8 bytes into the receive buffer
                // -------------------------------------------------------------
                S_IDLE: begin
                    if (rx_valid_i) begin
                        rx_buf[rx_cnt] <= rx_data_8_i;
                        if (rx_cnt == RX_LEN) begin
                            rx_cnt <= 3'd0;
                            state  <= S_GOT_8_BYTES;
                        end else begin
                            rx_cnt <= rx_cnt + 3'd1;
                        end
                    end
                end

                // -------------------------------------------------------------
                // Check header and compute checksum over all received bytes
                // -------------------------------------------------------------
                S_GOT_8_BYTES: begin
                    if (header_ok_c) begin
                        chk_sum <= rx_sum_c;
                        state   <= S_RECV_CHECKSUM;
                    end else begin
                        // Unexpected header: discard packet
                        state <= S_IDLE;
                    end
                end

                // -------------------------------------------------------------
                // Validate checksum (sum must be zero)
                // -------------------------------------------------------------
                S_RECV_CHECKSUM: begin
                    if (chk_sum == 8'd0) begin
                        res_r <= result_c;
                        state <= S_BUILD_RESPONSE;
                    end else begin
                        // Checksum mismatch: discard packet
                        state <= S_IDLE;
                    end
                end

                // -------------------------------------------------------------
                // Build the outgoing response packet
                // -------------------------------------------------------------
                S_BUILD_RESPONSE: begin
                    tx_buf[0] <= TX_HDR_HI;
                    tx_buf[1] <= TX_HDR_LO;
                    tx_buf[2] <= res_r[15:8];
                    tx_buf[3] <= res_r[7:0];
                    tx_buf[4] <= tx_checksum_c;
                    state     <= S_SEND_FIRST_BYTE;
                end

                // -------------------------------------------------------------
                // Launch the first response byte
                // -------------------------------------------------------------
                S_SEND_FIRST_BYTE: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= tx_buf[0];
                    tx_idx      <= 3'd1;
                    state       <= S_RESPONSE_READY;
                end

                // -------------------------------------------------------------
                // Send remaining bytes, one per tx_done_tick_i
                // -------------------------------------------------------------
                S_RESPONSE_READY: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx < TX_LEN) begin
                            tx_start_o  <= 1'b1;
                            tx_data_8_o <= tx_buf[tx_idx];
                            tx_idx      <= tx_idx + 3'd1;
                        end else begin
                            // Last byte has completed
                            tx_idx <= 3'd0;
                            state  <= S_IDLE;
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
