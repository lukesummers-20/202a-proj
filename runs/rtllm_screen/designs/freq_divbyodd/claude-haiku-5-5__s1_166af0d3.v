module freq_divbyodd #(
    parameter NUM_DIV = 5  // Odd divisor (default 5)
)(
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output wire clk_div   // Divided clock output
);

    // Number of bits required to hold counter values 0 .. NUM_DIV-1
    localparam CW   = (NUM_DIV > 1) ? $clog2(NUM_DIV) : 1;
    // Half count using integer truncation
    localparam HALF = NUM_DIV / 2;

    reg [CW-1:0] cnt1;      // Counter for positive clock edge
    reg [CW-1:0] cnt2;      // Counter for negative clock edge
    reg          clk_div1;  // Divider output, positive edge domain
    reg          clk_div2;  // Divider output, negative edge domain

    // Positive-edge counter and divider
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt1     <= {CW{1'b0}};
            clk_div1 <= 1'b1;
        end else begin
            if (cnt1 == NUM_DIV - 1)
                cnt1 <= {CW{1'b0}};
            else
                cnt1 <= cnt1 + 1'b1;

            // High during the first HALF counts, low for the remainder
            clk_div1 <= (cnt1 < HALF) ? 1'b1 : 1'b0;
        end
    end

    // Negative-edge counter and divider
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt2     <= {CW{1'b0}};
            clk_div2 <= 1'b1;
        end else begin
            if (cnt2 == NUM_DIV - 1)
                cnt2 <= {CW{1'b0}};
            else
                cnt2 <= cnt2 + 1'b1;

            // High during the first HALF counts, low for the remainder
            clk_div2 <= (cnt2 < HALF) ? 1'b1 : 1'b0;
        end
    end

    // Combine both edge-based dividers
    assign clk_div = clk_div1 | clk_div2;

endmodule
