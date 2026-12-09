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

    state_t      state;
    logic [2:0]  cnt;       // receive byte index
    logic [7:0]  acc;       // running byte sum (mod 256)
    logic [1:0]  wcnt;      // wait cycle counter
    logic [2:0]  tcnt;      // transmit byte index
    logic [15:0] hdr;
    logic [15:0] n1;
    logic [15:0] n2;
    logic [7:0]  op;
    logic [39:0] sr;       // response shift register

    logic [15:0] res;
    logic [7:0]  sum8;
    logic [7:0]  chk;
    logic [39:0] resp;

    always_comb begin
        case (op)
            8'h00:   res = n1 + n2;
            8'h01:   res = n1 - n2;
            default: res = 16'h0000;
        endcase
        sum8 = 8'hAB + 8'hCD + res[15:8] + res[7:0];
        chk  = 8'd0 - sum8;
        resp = {8'hAB, 8'hCD, res[15:8], res[7:0], chk};
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state       <= S_RX;
            cnt         <= 3'd0;
            acc         <= 8'd0;
            wcnt        <= 2'd0;
            tcnt        <= 3'd0;
            hdr         <= 16'h0000;
            n1          <= 16'h0000;
            n2          <= 16'h0000;
            op          <= 8'h00;
            sr          <= 40'd0;
            tx_start_o  <= 1'b0;
            tx_data_8_o <= 8'h00;
        end
        else begin
            case (state)
                S_RX: begin
                    if (rx_valid_i) begin
                        case (cnt)
                            3'd0: begin
                                hdr[15:8] <= rx_data_8_i;
                                acc       <= acc + rx_data_8_i;
                                cnt       <= 3'd1;
                            end
                            3'd1: begin
                                hdr[7:0] <= rx_data_8_i;
                                acc      <= acc + rx_data_8_i;
                                cnt      <= 3'd2;
                            end
                            3'd2: begin
                                n1[15:8] <= rx_data_8_i;
                                acc      <= acc + rx_data_8_i;
                                cnt      <= 3'd3;
                            end
                            3'd3: begin
                                n1[7:0] <= rx_data_8_i;
                                acc     <= acc + rx_data_8_i;
                                cnt     <= 3'd4;
                            end
                            3'd4: begin
                                n2[15:8] <= rx_data_8_i;
                                acc      <= acc + rx_data_8_i;
                                cnt      <= 3'd5;
                            end
                            3'd5: begin
                                n2[7:0] <= rx_data_8_i;
                                acc     <= acc + rx_data_8_i;
                                cnt     <= 3'd6;
                            end
                            3'd6: begin
                                op  <= rx_data_8_i;
                                acc <= acc + rx_data_8_i;
                                cnt <= 3'd7;
                            end
                            default: begin
                                // eighth byte (checksum)
                                cnt <= 3'd0;
                                acc <= 8'd0;
                                if ((hdr == 16'hBACD) && ((acc + rx_data_8_i) == 8'd0)) begin
                                    state <= S_WAIT;
                                    wcnt  <= 2'd0;
                                end
                            end
                        endcase
                    end
                end

                S_WAIT: begin
                    if (wcnt == 2'd3) begin
                        state       <= S_TX;
                        tx_start_o  <= 1'b1;
                        tx_data_8_o <= resp[39:32];
                        sr          <= resp;
                        tcnt        <= 3'd0;
                    end
                    else begin
                        wcnt <= wcnt + 2'd1;
                    end
                end

                S_TX: begin
                    if (tx_done_tick_i) begin
                        if (tcnt == 3'd4) begin
                            tx_start_o <= 1'b0;
                            state      <= S_RX;
                            cnt        <= 3'd0;
                            acc        <= 8'd0;
                        end
                        else begin
                            tcnt        <= tcnt + 3'd1;
                            sr          <= sr << 8;
                            tx_data_8_o <= sr[31:24];
                        end
                    end
                end

                default: state <= S_RX;
            endcase
        end
    end

endmodule
