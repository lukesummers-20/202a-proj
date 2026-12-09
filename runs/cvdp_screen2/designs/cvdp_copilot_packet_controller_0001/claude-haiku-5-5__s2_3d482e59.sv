module packet_controller (
    input  logic       clk,             // clock
    input  logic       rst,             // active-high asynchronous reset
    input  logic       rx_valid_i,      // 1 for one cycle per received byte
    input  logic [7:0] rx_data_8_i,     // received byte, valid when rx_valid_i = 1
    input  logic       tx_done_tick_i,  // 1 for one cycle when the current response byte has been sent
    output logic       tx_start_o,      // 1 while a response is being transmitted (registered)
    output logic [7:0] tx_data_8_o      // current response byte (registered)
);

    typedef enum logic [2:0] {
        S_RX = 3'd0,
        S_W1 = 3'd1,
        S_W2 = 3'd2,
        S_W3 = 3'd3,
        S_W4 = 3'd4,
        S_TX = 3'd5
    } state_t;

    state_t     state;
    logic [2:0] cnt;      // received byte index within packet
    logic [2:0] idx;      // response byte index
    logic [7:0] hdr_hi;
    logic [7:0] hdr_lo;
    logic [7:0] n1_hi;
    logic [7:0] n1_lo;
    logic [7:0] n2_hi;
    logic [7:0] n2_lo;
    logic [7:0] opc;
    logic [7:0] sum;      // running byte sum of current packet

    logic [15:0] num1;
    logic [15:0] num2;
    logic [15:0] result;
    logic [7:0]  res_hi;
    logic [7:0]  res_lo;
    logic [7:0]  chk;
    logic [7:0]  nb;      // byte for index idx+1

    assign num1 = {n1_hi, n1_lo};
    assign num2 = {n2_hi, n2_lo};

    always_comb begin
        case (opc)
            8'h00:   result = num1 + num2;
            8'h01:   result = num1 - num2;
            default: result = 16'h0000;
        endcase
    end

    assign res_hi = result[15:8];
    assign res_lo = result[7:0];
    assign chk    = 8'h00 - (8'hAB + 8'hCD + res_hi + res_lo);

    always_comb begin
        case (idx)
            3'd0:    nb = 8'hCD;
            3'd1:    nb = res_hi;
            3'd2:    nb = res_lo;
            3'd3:    nb = chk;
            default: nb = 8'h00;
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= S_RX;
            cnt        <= 3'd0;
            idx        <= 3'd0;
            hdr_hi     <= 8'h00;
            hdr_lo     <= 8'h00;
            n1_hi      <= 8'h00;
            n1_lo      <= 8'h00;
            n2_hi      <= 8'h00;
            n2_lo      <= 8'h00;
            opc        <= 8'h00;
            sum        <= 8'h00;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'h00;
        end else begin
            case (state)
                S_RX: begin
                    if (rx_valid_i) begin
                        case (cnt)
                            3'd0: hdr_hi <= rx_data_8_i;
                            3'd1: hdr_lo <= rx_data_8_i;
                            3'd2: n1_hi  <= rx_data_8_i;
                            3'd3: n1_lo  <= rx_data_8_i;
                            3'd4: n2_hi  <= rx_data_8_i;
                            3'd5: n2_lo  <= rx_data_8_i;
                            3'd6: opc    <= rx_data_8_i;
                            default: ;
                        endcase

                        if (cnt == 3'd0)
                            sum <= rx_data_8_i;
                        else
                            sum <= sum + rx_data_8_i;

                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if ((hdr_hi == 8'hBA) && (hdr_lo == 8'hCD) &&
                                ((sum + rx_data_8_i) == 8'h00)) begin
                                state <= S_W1;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_W1: state <= S_W2;
                S_W2: state <= S_W3;
                S_W3: state <= S_W4;

                S_W4: begin
                    tx_start_o  <= 1'b1;
                    tx_data_8_o <= 8'hAB;
                    idx         <= 3'd0;
                    state       <= S_TX;
                end

                S_TX: begin
                    if (tx_done_tick_i) begin
                        if (idx == 3'd4) begin
                            tx_start_o <= 1'b0;
                            idx        <= 3'd0;
                            state      <= S_RX;
                        end else begin
                            idx         <= idx + 3'd1;
                            tx_data_8_o <= nb;
                        end
                    end
                end

                default: state <= S_RX;
            endcase
        end
    end

endmodule
