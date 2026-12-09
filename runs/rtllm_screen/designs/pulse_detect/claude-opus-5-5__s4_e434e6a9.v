module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam S_IDLE = 2'd0;   // initial / no useful history
    localparam S_ZERO = 2'd1;   // last sampled bit was 0
    localparam S_ONE  = 2'd2;   // last two sampled bits were 0,1

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    data_out <= 1'b0;
                    if (data_in)
                        state <= S_IDLE;
                    else
                        state <= S_ZERO;
                end

                S_ZERO: begin
                    data_out <= 1'b0;
                    if (data_in)
                        state <= S_ONE;
                    else
                        state <= S_ZERO;
                end

                S_ONE: begin
                    if (~data_in) begin
                        // 0 -> 1 -> 0 detected: end of pulse
                        data_out <= 1'b1;
                        state    <= S_ZERO;   // this 0 may start a new pulse
                    end else begin
                        data_out <= 1'b0;
                        state    <= S_IDLE;   // 0 -> 1 -> 1 : not a pulse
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
