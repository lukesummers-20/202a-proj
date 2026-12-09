module freq_divbyfrac(
    input   clk,
    input   rst_n,
    output  clk_div
);

    parameter MUL2_DIV_CLK = 7;

    reg [3:0] cnt;

    // Counter: cycles through 0 .. MUL2_DIV_CLK-1 on the rising edge
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt <= 4'd0;
        else if (cnt == MUL2_DIV_CLK - 1)
            cnt <= 4'd0;
        else
            cnt <= cnt + 1'b1;
    end

    // Positive-edge intermediate clock
    reg clk_ave_r;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_ave_r <= 1'b0;
        else if (cnt == 4'd0)
            clk_ave_r <= 1'b1;
        else if (cnt == (MUL2_DIV_CLK / 2) + 1)
            clk_ave_r <= 1'b1;
        else
            clk_ave_r <= 1'b0;
    end

    // Negative-edge adjust clock (extends by half a source cycle)
    reg clk_adjust_r;
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_adjust_r <= 1'b0;
        else if (cnt == 4'd1)
            clk_adjust_r <= 1'b1;
        else if (cnt == (MUL2_DIV_CLK / 2) + 1)
            clk_adjust_r <= 1'b1;
        else
            clk_adjust_r <= 1'b0;
    end

    assign clk_div = clk_adjust_r | clk_ave_r;

endmodule
