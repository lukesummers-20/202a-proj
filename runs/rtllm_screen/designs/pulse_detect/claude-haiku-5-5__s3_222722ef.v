module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    // IDLE : no useful prefix (last sample was 1, or nothing seen yet)
    // ZERO : last sample was 0 (first half of a 0->1->0 pattern)
    // ONE  : sampled 0 then 1 (second half seen, waiting for closing 0)
    localparam [1:0] IDLE = 2'd0,
                     ZERO = 2'd1,
                     ONE  = 2'd2;

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= IDLE;
            data_out <= 1'b0;
        end else begin
            // Output: pulse completes when in ONE and current input is 0
            data_out <= (state == ONE) && (data_in == 1'b0);

            // State transitions
            case (state)
                IDLE: begin
                    if (data_in == 1'b0)
                        state <= ZERO;
                    else
                        state <= IDLE;
                end
                ZERO: begin
                    if (data_in == 1'b1)
                        state <= ONE;
                    else
                        state <= ZERO;
                end
                ONE: begin
                    if (data_in == 1'b0)
                        state <= ZERO;   // closing 0 of pulse; may start a new one
                    else
                        state <= IDLE;   // 0->1->1 breaks the pattern
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule
