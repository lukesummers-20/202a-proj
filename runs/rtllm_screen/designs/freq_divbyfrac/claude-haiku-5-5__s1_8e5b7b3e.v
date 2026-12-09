module freq_divbyfrac (
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output wire clk_div   // Fractionally divided clock (3.5x)
);

    // 3.5x division: one output period = 7 half clock periods.
    // Output is high for the first 3 half-steps and low for the next 4.
    localparam MUL2_DIV_CLK = 7;

    reg  [2:0] cnt;        // Half-clock step counter (0..6), advances on every clk edge
    reg        clk_p;      // Intermediate clock updated on the positive edge
    reg        clk_n;      // Intermediate clock updated on the negative edge

    wire [2:0] next_cnt;
    wire       lvl;

    assign next_cnt = (cnt == MUL2_DIV_CLK-1) ? 3'd0 : cnt + 3'd1;
    assign lvl      = (next_cnt <= 3'd2);   // High during steps 0,1,2; low during 3..6

    // Half-step counter: advances on every edge of clk (dual-edge)
    always @(posedge clk or negedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt <= 3'd0;
        else
            cnt <= next_cnt;
    end

    // Positive-edge-driven intermediate clock
    always @(posedge clk or negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_p <= 1'b0;
        else if (clk)
            clk_p <= lvl;
        else
            clk_p <= 1'b0;
    end

    // Negative-edge-driven (phase-adjusted) intermediate clock
    always @(posedge clk or negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_n <= 1'b0;
        else if (clk)
            clk_n <= 1'b0;
        else
            clk_n <= lvl;
    end

    // Final fractional divided clock: OR of the two intermediate clocks
    assign clk_div = clk_p | clk_n;

endmodule
