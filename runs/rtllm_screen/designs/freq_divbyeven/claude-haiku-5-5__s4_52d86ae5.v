module freq_divbyeven #(
    parameter NUM_DIV = 6  // Division factor (must be even, 2 to 32 with 4-bit counter)
)(
    input  wire clk,       // Input clock
    input  wire rst_n,     // Active-low asynchronous reset
    output reg  clk_div    // Divided clock output
);

    // Terminal count: toggle every NUM_DIV/2 input cycles
    localparam [3:0] HALF_MINUS_1 = (NUM_DIV / 2) - 1;

    reg [3:0] cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 4'd0;
            clk_div <= 1'b0;
        end
        else begin
            if (cnt < HALF_MINUS_1) begin
                cnt <= cnt + 4'd1;
            end
            else begin
                cnt     <= 4'd0;
                clk_div <= ~clk_div;
            end
        end
    end

endmodule
