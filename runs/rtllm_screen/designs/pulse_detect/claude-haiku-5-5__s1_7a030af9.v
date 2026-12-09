module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam [1:0] S_IDLE = 2'd0,  // no leading 0 seen yet
                     S_ZERO = 2'd1,  // last sample was 0 (ready for 0->1)
                     S_ONE  = 2'd2,  // saw 0 then 1 (waiting for trailing 0)
                     S_WAIT = 2'd3;  // saw 1 after the rising edge, waiting for 0

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end else begin
            // Default: no pulse ending in this cycle
            data_out <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (!data_in)
                        state <= S_ZERO;
                    else
                        state <= S_IDLE;
                end

                S_ZERO: begin
                    if (data_in)
                        state <= S_ONE;
                    else
                        state <= S_ZERO;
                end

                S_ONE: begin
                    if (!data_in) begin
                        // 0 -> 1 -> 0 completed: pulse end
                        state    <= S_ZERO;
                        data_out <= 1'b1;
                    end else begin
                        state <= S_WAIT;
                    end
                end

                S_WAIT: begin
                    if (!data_in)
                        state <= S_ZERO;
                    else
                        state <= S_WAIT;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
