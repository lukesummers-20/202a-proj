module freq_divbyeven #(
    parameter NUM_DIV = 6  // Division factor (must be even, 2 to 32)
)(
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output reg  clk_div   // Divided clock output
);

    // Terminal count: number of input cycles per half period minus one
    localparam [3:0] HALF_CNT = (NUM_DIV / 2) - 1;

    reg [3:0] cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 4'd0;
            clk_div <= 1'b0;
        end
        else if (cnt == HALF_CNT) begin
            cnt     <= 4'd0;
            clk_div <= ~clk_div;
        end
        else begin
            cnt     <= cnt + 4'd1;
            clk_div <= clk_div;
        end
    end

endmodule
