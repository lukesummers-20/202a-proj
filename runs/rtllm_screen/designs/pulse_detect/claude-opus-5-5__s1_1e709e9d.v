module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam S_IDLE = 2'd0;  // no valid leading 0 seen yet (or after "11")
    localparam S_ZERO = 2'd1;  // last sampled bit was 0
    localparam S_ONE  = 2'd2;  // sequence "0 1" seen

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end
        else begin
            case (state)
                S_IDLE: begin
                    data_out <= 1'b0;
                    if (data_in == 1'b0)
                        state <= S_ZERO;
                    else
                        state <= S_IDLE;
                end

                S_ZERO: begin
                    data_out <= 1'b0;
                    if (data_in == 1'b1)
                        state <= S_ONE;
                    else
                        state <= S_ZERO;
                end

                S_ONE: begin
                    if (data_in == 1'b0) begin
                        // "0 1 0" completed: pulse end
                        data_out <= 1'b1;
                        state    <= S_ZERO;   // trailing 0 may start next pulse
                    end
                    else begin
                        // "0 1 1" : not a pulse
                        data_out <= 1'b0;
                        state    <= S_IDLE;
                    end
                end

                default: begin
                    data_out <= 1'b0;
                    state    <= S_IDLE;
                end
            endcase
        end
    end

endmodule
