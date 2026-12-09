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
        S_RX   = 2'd0,
        S_WAIT = 2'd1,
        S_TX   = 2'd2
    } state_t;

    state_t     state;
    logic [2:0] cnt;       // received byte index 0..7
    logic [1:0] wcnt;      // wait counter
    logic [2:0] txi;       // response byte index 0..4
    logic [7:0] sum;       // running modulo-256 sum of received bytes

    logic [15:0] hdr;
    logic [15:0] num1;
    logic [15:0] num2;
    logic [7:0]  opc;

    logic [15:0] res;
    logic [7:0]  res_chk;
    logic [7:0]  nxt_byte;
    logic [2:0]  nxt_idx;
    logic        pkt_valid;
    logic [7:0]  rx_sum;

    // Result computation (stable during transmission)
    always_comb begin
        case (opc)
            8'h00:   res = num1 + num2;
            8'h01:   res = num1 - num2;
            default: res = 16'h0000;
        endcase
        res_chk = 8'h00 - (8'hAB + 8'hCD + res[15:8] + res[7:0]);
    end

    // Packet validity at the eighth byte (includes the current byte)
    always_comb begin
        rx_sum    = sum + rx_data_8_i;
        pkt_valid = (hdr == 16'hBACD) && (rx_sum == 8'h00);
    end

    // Response byte selection for index txi+1
    always_comb begin
        nxt_idx = txi + 3'd1;
        case (nxt_idx)
            3'd0:    nxt_byte = 8'hAB;
            3'd1:    nxt_byte = 8'hCD;
            3'd2:    nxt_byte = res[15:8];
            3'd3:    nxt_byte = res[7:0];
            3'd4:    nxt_byte = res_chk;
            default: nxt_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= S_RX;
            cnt        <= 3'd0;
            wcnt       <= 2'd0;
            txi        <= 3'd0;
            sum        <= 8'h00;
            hdr        <= 16'h0000;
            num1       <= 16'h0000;
            num2       <= 16'h0000;
            opc        <= 8'h00;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'h00;
        end else begin
            case (state)
                S_RX: begin
                    if (rx_valid_i) begin
                        sum <= rx_sum;
                        case (cnt)
                            3'd0: hdr[15:8] <= rx_data_8_i;
                            3'd1: hdr[7:0]  <= rx_data_8_i;
                            3'd2: num1[15:8] <= rx_data_8_i;
                            3'd3: num1[7:0]  <= rx_data_8_i;
                            3'd4: num2[15:8] <= rx_data_8_i;
                            3'd5: num2[7:0]  <= rx_data_8_i;
                            3'd6: opc        <= rx_data_8_i;
                            default: ;
                        endcase
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            sum <= 8'h00;
                            if (pkt_valid) begin
                                state <= S_WAIT;
                                wcnt  <= 2'd0;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_WAIT: begin
                    if (wcnt == 2'd3) begin
                        state       <= S_TX;
                        tx_start_o  <= 1'b1;
                        tx_data_8_o <= 8'hAB;
                        txi         <= 3'd0;
                    end else begin
                        wcnt <= wcnt + 2'd1;
                    end
                end

                S_TX: begin
                    if (tx_done_tick_i) begin
                        if (txi == 3'd4) begin
                            tx_start_o <= 1'b0;
                            state      <= S_RX;
                            txi        <= 3'd0;
                        end else begin
                            txi         <= txi + 3'd1;
                            tx_data_8_o <= nxt_byte;
                        end
                    end
                end

                default: state <= S_RX;
            endcase
        end
    end

endmodule
