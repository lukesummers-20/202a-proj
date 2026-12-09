module freq_divbyfrac (
    input  wire clk,
    input  wire rst_n,
    output wire clk_div
);

    parameter MUL2_DIV_CLK = 7;   // 2 * 3.5

    reg [3:0] cnt;
    reg       clk_ave_r;
    reg       clk_adjust_r;

    // Counter: 0 .. MUL2_DIV_CLK-1 (7 source clocks = 2 output periods)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt <= 4'd0;
        else if (cnt == MUL2_DIV_CLK - 1)
            cnt <= 4'd0;
        else
            cnt <= cnt + 4'd1;
    end

    // Positive-edge generated pulse (one full source cycle wide)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_ave_r <= 1'b0;
        else if ((cnt == 4'd0) || (cnt == (MUL2_DIV_CLK/2) + 1))
            clk_ave_r <= 1'b1;
        else
            clk_ave_r <= 1'b0;
    end

    // Negative-edge generated adjust pulse (shifted by half a cycle)
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_adjust_r <= 1'b0;
        else if ((cnt == 4'd1) || (cnt == (MUL2_DIV_CLK/2) + 1))
            clk_adjust_r <= 1'b1;
        else
            clk_adjust_r <= 1'b0;
    end

    // Combined output: 3 half-cycles high, 4 half-cycles low, period = 3.5 clk
    assign clk_div = clk_ave_r | clk_adjust_r;

endmodule
