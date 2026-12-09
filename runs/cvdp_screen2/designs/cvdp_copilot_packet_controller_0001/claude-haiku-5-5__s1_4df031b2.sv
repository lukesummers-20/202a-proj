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
        S_RX   = 2'd0,   // receiving packet bytes
        S_WAIT = 2'd1,   // gap of four edges after the eighth byte
        S_TX   = 2'd2    // transmitting response bytes
    } state_t;

    state_t     state;
    logic [2:0] rx_cnt;
    logic [1:0] wcnt;
    logic [2:0] tidx;
    logic [7:0] sum;
    logic [15:0] hdr;
    logic [15:0] num1;
    logic [15:0] num2;
    logic [7:0] opc;

    logic [15:0] res;
    logic [7:0]  rh;
    logic [7:0]  rl;
    logic [7:0]  chk;
    logic [7:0]  nxt;

    // Combinational response computation (operands are stable during WAIT/TX)
    always_comb begin
        if (opc == 8'h00)
            res = num1 + num2;
        else if (opc == 8'h01)
            res = num1 - num2;
        else
            res = 16'h0000;
        rh = res[15:8];
        rl = res[7:0];
        chk = 8'h00 - (8'hAB + 8'hCD + rh + rl);
        case (tidx)
            3'd0:    nxt = 8'hCD;
            3'd1:    nxt = rh;
            3'd2:    nxt = rl;
            3'd3:    nxt = chk;
            default: nxt = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_RX;
            rx_cnt     <= 3'd0;
            wcnt       <= 2'd0;
            tidx       <= 3'd0;
            sum        <= 8'd0;
            hdr        <= 16'd0;
            num1       <= 16'd0;
            num2       <= 16'd0;
            opc        <= 8'd0;
            tx_start_o <= 1'b0;
            tx_data_8_o <= 8'd0;
        end
        else begin
            case (state)
                S_RX: begin
                    if (rx_valid_i) begin
                        case (rx_cnt)
                            3'd0: hdr[15:8] <= rx_data_8_i;
                            3'd1: hdr[7:0]  <= rx_data_8_i;
                            3'd2: num1[15:8] <= rx_data_8_i;
                            3'd3: num1[7:0]  <= rx_data_8_i;
                            3'd4: num2[15:8] <= rx_data_8_i;
                            3'd5: num2[7:0]  <= rx_data_8_i;
                            3'd6: opc        <= rx_data_8_i;
                            default: ;
                        endcase
                        if (rx_cnt == 3'd0)
                            sum <= rx_data_8_i;
                        else
                            sum <= sum + rx_data_8_i;

                        if (rx_cnt == 3'd7) begin
                            rx_cnt <= 3'd0;
                            wcnt   <= 2'd0;
                            state  <= S_WAIT;
                        end
                        else begin
                            rx_cnt <= rx_cnt + 3'd1;
                        end
                    end
                end

                S_WAIT: begin
                    if (wcnt != 2'd3) begin
                        wcnt <= wcnt + 2'd1;
                    end
                    else begin
                        if ((hdr == 16'hBACD) && (sum == 8'h00)) begin
                            tx_start_o  <= 1'b1;
                            tx_data_8_o <= 8'hAB;
                            tidx        <= 3'd0;
                            state       <= S_TX;
                        end
                        else begin
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (tx_done_tick_i) begin
                        if (tidx == 3'd4) begin
                            tx_start_o <= 1'b0;
                            state      <= S_RX;
                        end
                        else begin
                            tidx        <= tidx + 3'd1;
                            tx_data_8_o <= nxt;
                        end
                    end
                end

                default: state <= S_RX;
            endcase
        end
    end

endmodule
