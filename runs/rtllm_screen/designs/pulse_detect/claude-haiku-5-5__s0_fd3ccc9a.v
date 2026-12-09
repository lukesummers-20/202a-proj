module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam [1:0] S_IDLE  = 2'd0; // no valid prefix (last sample was 1, or start)
    localparam [1:0] S_ZERO  = 2'd1; // seen 0
    localparam [1:0] S_ZERO_ONE = 2'd2; // seen 0 -> 1

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end else begin
            data_out <= 1'b0; // default: no pulse end this cycle
            case (state)
                S_IDLE: begin
                    if (data_in == 1'b0)
                        state <= S_ZERO;
                    else
                        state <= S_IDLE;
                end

                S_ZERO: begin
                    if (data_in == 1'b1)
                        state <= S_ZERO_ONE;
                    else
                        state <= S_ZERO;
                end

                S_ZERO_ONE: begin
                    if (data_in == 1'b0) begin
                        // 0 -> 1 -> 0 completed: pulse end
                        data_out <= 1'b1;
                        state    <= S_ZERO; // last 0 may start a new pulse
                    end else begin
                        state <= S_IDLE;    // 0 -> 1 -> 1 is not a valid prefix
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
