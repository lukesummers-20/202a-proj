module freq_divbyeven #(
    parameter NUM_DIV = 6  // Division factor (must be even, valid range 2 to 32)
) (
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output reg  clk_div   // Divided clock output
);

    // 4-bit counter
    reg [3:0] cnt;

    // Terminal count: toggle every NUM_DIV/2 input cycles
    localparam [3:0] HALF_LIMIT = (NUM_DIV / 2) - 1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 4'd0;
            clk_div <= 1'b0;
        end
        else begin
            if (cnt < HALF_LIMIT) begin
                cnt <= cnt + 4'd1;
            end
            else begin
                cnt     <= 4'd0;
                clk_div <= ~clk_div;
            end
        end
    end

endmodule
