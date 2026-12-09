module freq_divbyfrac (
    input  wire clk,
    input  wire rst_n,
    output wire clk_div
);

    parameter MUL2_DIV_CLK = 7;

    reg [3:0] cnt;
    reg       clk_ave_r;
    reg       clk_adjust_r;

    // Counter: cycles through MUL2_DIV_CLK source clock cycles
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt <= 4'd0;
        else if (cnt == MUL2_DIV_CLK - 1)
            cnt <= 4'd0;
        else
            cnt <= cnt + 4'd1;
    end

    // Positive-edge generated pulse
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_ave_r <= 1'b0;
        else if (cnt == 0)
            clk_ave_r <= 1'b1;
        else if (cnt == (MUL2_DIV_CLK / 2) + 1)
            clk_ave_r <= 1'b1;
        else
            clk_ave_r <= 1'b0;
    end

    // Negative-edge generated adjust pulse (extends by half a cycle)
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_adjust_r <= 1'b0;
        else if (cnt == 1)
            clk_adjust_r <= 1'b1;
        else if (cnt == (MUL2_DIV_CLK / 2) + 1)
            clk_adjust_r <= 1'b1;
        else
            clk_adjust_r <= 1'b0;
    end

    assign clk_div = clk_adjust_r | clk_ave_r;

endmodule
