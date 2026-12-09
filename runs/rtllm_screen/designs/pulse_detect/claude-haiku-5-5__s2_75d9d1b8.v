module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam [1:0] S_INIT = 2'd0,  // no leading 0 seen yet
                     S_ZERO = 2'd1,  // last sample was 0 (start of a potential pulse)
                     S_ONE  = 2'd2;  // saw 0 -> 1 (waiting for the closing 0)

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_INIT;
            data_out <= 1'b0;
        end else begin
            // Default output: no pulse completed this cycle
            data_out <= 1'b0;

            case (state)
                S_INIT: begin
                    if (data_in == 1'b0)
                        state <= S_ZERO;
                    else
                        state <= S_INIT;
                end

                S_ZERO: begin
                    if (data_in == 1'b1)
                        state <= S_ONE;
                    else
                        state <= S_ZERO;
                end

                S_ONE: begin
                    if (data_in == 1'b0) begin
                        // 0 -> 1 -> 0 completed: pulse end detected
                        data_out <= 1'b1;
                        state    <= S_ZERO; // this 0 may start the next pulse
                    end else begin
                        // 1 -> 1 breaks the 0-1-0 pattern
                        state <= S_INIT;
                    end
                end

                default: state <= S_INIT;
            endcase
        end
    end

endmodule
