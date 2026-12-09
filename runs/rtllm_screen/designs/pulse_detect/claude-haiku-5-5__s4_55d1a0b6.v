module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam [1:0] S_IDLE = 2'd0,  // No 0 seen yet (or waiting for a fresh start)
                     S_ZERO = 2'd1,  // Seen a 0
                     S_ONE  = 2'd2;  // Seen 0 followed by 1

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end else begin
            data_out <= 1'b0;  // Default: no pulse end this cycle
            case (state)
                S_IDLE: begin
                    if (data_in == 1'b0)
                        state <= S_ZERO;
                    else
                        state <= S_IDLE;
                end

                S_ZERO: begin
                    if (data_in == 1'b1)
                        state <= S_ONE;
                    else
                        state <= S_ZERO;
                end

                S_ONE: begin
                    if (data_in == 1'b0) begin
                        // 0 -> 1 -> 0 completed: pulse end
                        data_out <= 1'b1;
                        state    <= S_ZERO;  // This 0 can start a new pulse
                    end else begin
                        state <= S_ONE;      // Hold while input stays high
                    end
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
