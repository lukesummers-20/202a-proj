module packet_controller (
    input  logic       clk,             // clock
    input  logic       rst,             // active-high asynchronous reset
    input  logic       rx_valid_i,      // 1 for one cycle per received byte
    input  logic [7:0] rx_data_8_i,     // received byte, valid when rx_valid_i = 1
    input  logic       tx_done_tick_i,  // 1 for one cycle when the current response byte has been sent
    output logic       tx_start_o,      // 1 while a response is being transmitted (registered)
    output logic [7:0] tx_data_8_o      // current response byte (registered)
);

    typedef enum logic [1:0] {
        S_RX  = 2'd0,   // receiving packet bytes
        S_DLY = 2'd1,   // four-cycle delay before transmission
        S_TX  = 2'd2    // transmitting response bytes
    } state_t;

    state_t      state;
    logic [2:0]  rx_cnt;
    logic [7:0]  acc;
    logic        hdr_ok;
    logic [15:0] num1;
    logic [15:0] num2;
    logic [7:0]  opcode;
    logic [1:0]  dly_cnt;
    logic [2:0]  tx_idx;

    logic [15:0] result;
    logic [7:0]  res_hi;
    logic [7:0]  res_lo;
    logic [7:0]  res_chk;
    logic [7:0]  rsum;

    always_comb begin
        if (opcode == 8'h00)
            result = num1 + num2;
        else if (opcode == 8'h01)
            result = num1 - num2;
        else
            result = 16'h0000;
        res_hi  = result[15:8];
        res_lo  = result[7:0];
        rsum    = 8'hAB + 8'hCD + res_hi + res_lo;
        res_chk = 8'h00 - rsum;
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= S_RX;
            rx_cnt     <= 3'd0;
            acc        <= 8'd0;
            hdr_ok     <= 1'b0;
            num1       <= 16'd0;
            num2       <= 16'd0;
            opcode     <= 8'd0;
            dly_cnt    <= 2'd0;
            tx_idx     <= 3'd0;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'd0;
        end
        else begin
            case (state)
                S_RX: begin
                    if (rx_valid_i) begin
                        rx_cnt <= rx_cnt + 3'd1;
                        acc    <= (rx_cnt == 3'd0) ? rx_data_8_i : (acc + rx_data_8_i);
                        case (rx_cnt)
                            3'd0: hdr_ok <= (rx_data_8_i == 8'hBA);
                            3'd1: hdr_ok <= hdr_ok && (rx_data_8_i == 8'hCD);
                            3'd2: num1[15:8] <= rx_data_8_i;
                            3'd3: num1[7:0]  <= rx_data_8_i;
                            3'd4: num2[15:8] <= rx_data_8_i;
                            3'd5: num2[7:0]  <= rx_data_8_i;
                            3'd6: opcode     <= rx_data_8_i;
                            default: ;
                        endcase
                        if (rx_cnt == 3'd7) begin
                            // checksum byte: sum of all eight bytes must be zero
                            if (hdr_ok && ((acc + rx_data_8_i) == 8'd0)) begin
                                state   <= S_DLY;
                                dly_cnt <= 2'd0;
                            end
                            rx_cnt <= 3'd0;
                        end
                    end
                end

                S_DLY: begin
                    dly_cnt <= dly_cnt + 2'd1;
                    if (dly_cnt == 2'd3) begin
                        tx_start_o  <= 1'b1;
                        tx_data_8_o <= 8'hAB;
                        tx_idx      <= 3'd0;
                        state       <= S_TX;
                    end
                end

                S_TX: begin
                    if (tx_done_tick_i) begin
                        if (tx_idx == 3'd4) begin
                            tx_start_o <= 1'b0;
                            state      <= S_RX;
                            tx_idx     <= 3'd0;
                        end
                        else begin
                            tx_idx <= tx_idx + 3'd1;
                            case (tx_idx)
                                3'd0: tx_data_8_o <= 8'hCD;
                                3'd1: tx_data_8_o <= res_hi;
                                3'd2: tx_data_8_o <= res_lo;
                                3'd3: tx_data_8_o <= res_chk;
                                default: ;
                            endcase
                        end
                    end
                end

                default: state <= S_RX;
            endcase
        end
    end

endmodule
