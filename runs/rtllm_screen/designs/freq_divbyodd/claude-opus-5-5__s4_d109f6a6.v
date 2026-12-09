module freq_divbyodd #(
    parameter NUM_DIV = 5
)(
    input  wire clk,
    input  wire rst_n,
    output wire clk_div
);

    // Counter width large enough for NUM_DIV-1
    localparam CW = (NUM_DIV <= 2) ? 1 : $clog2(NUM_DIV);

    reg [CW-1:0] cnt1;
    reg [CW-1:0] cnt2;
    reg          clk_div1;
    reg          clk_div2;

    // Positive-edge counter
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt1 <= {CW{1'b0}};
        else if (cnt1 < NUM_DIV - 1)
            cnt1 <= cnt1 + 1'b1;
        else
            cnt1 <= {CW{1'b0}};
    end

    // Positive-edge divider
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_div1 <= 1'b1;
        else if (cnt1 < (NUM_DIV - 1) / 2)
            clk_div1 <= 1'b1;
        else
            clk_div1 <= 1'b0;
    end

    // Negative-edge counter
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt2 <= {CW{1'b0}};
        else if (cnt2 < NUM_DIV - 1)
            cnt2 <= cnt2 + 1'b1;
        else
            cnt2 <= {CW{1'b0}};
    end

    // Negative-edge divider
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n)
            clk_div2 <= 1'b1;
        else if (cnt2 < (NUM_DIV - 1) / 2)
            clk_div2 <= 1'b1;
        else
            clk_div2 <= 1'b0;
    end

    assign clk_div = clk_div1 | clk_div2;

endmodule
