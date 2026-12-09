module freq_divbyfrac (
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output wire clk_div   // Fractionally divided clock output (3.5x)
);

    // 3.5x division = 7 half-clock steps per output period
    localparam MUL2_DIV_CLK = 7;

    // Half-step counter: advances on every edge of clk (both edges)
    reg [2:0] cnt;

    // Intermediate clocks
    reg clk_p;   // Generated on the positive edge
    reg clk_n;   // Generated on the negative edge

    // Half-step counter, updated on both clock edges
    always @(posedge clk or negedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt <= 3'd0;
        else if (cnt == MUL2_DIV_CLK - 1)
            cnt <= 3'd0;
        else
            cnt <= cnt + 3'd1;
    end

    // Positive-edge intermediate clock:
    // high during the first 2 half-steps of the period (rising edge aligned)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_p <= 1'b0;
        else
            clk_p <= (cnt == 3'd6) || (cnt == 3'd0) || (cnt == 3'd1);
    end

    // Negative-edge intermediate clock:
    // extends the high phase by half a source clock cycle
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_n <= 1'b0;
        else
            clk_n <= (cnt == 3'd0) || (cnt == 3'd1) || (cnt == 3'd2);
    end

    // Final output: logical OR of the two intermediate clocks
    assign clk_div = clk_p | clk_n;

endmodule
