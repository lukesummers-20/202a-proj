module freq_divbyodd #(
    parameter NUM_DIV = 5
)(
    input  wire clk,
    input  wire rst_n,
    output wire clk_div
);

    // Number of counter values used for the high phase (integer truncation)
    localparam HALF = NUM_DIV / 2;
    localparam CW   = (NUM_DIV > 1) ? $clog2(NUM_DIV) : 1;

    reg [CW-1:0] cnt1;   // counter on rising edge
    reg [CW-1:0] cnt2;   // counter on falling edge
    reg          clk_div1;
    reg          clk_div2;

    // Rising-edge counter and divider
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt1     <= {CW{1'b0}};
            clk_div1 <= 1'b1;
        end else begin
            if (cnt1 == NUM_DIV - 1)
                cnt1 <= {CW{1'b0}};
            else
                cnt1 <= cnt1 + 1'b1;

            clk_div1 <= (cnt1 < HALF) ? 1'b1 : 1'b0;
        end
    end

    // Falling-edge counter and divider
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt2     <= {CW{1'b0}};
            clk_div2 <= 1'b1;
        end else begin
            if (cnt2 == NUM_DIV - 1)
                cnt2 <= {CW{1'b0}};
            else
                cnt2 <= cnt2 + 1'b1;

            clk_div2 <= (cnt2 < HALF) ? 1'b1 : 1'b0;
        end
    end

    // Combine both edge-based dividers
    assign clk_div = clk_div1 | clk_div2;

endmodule
