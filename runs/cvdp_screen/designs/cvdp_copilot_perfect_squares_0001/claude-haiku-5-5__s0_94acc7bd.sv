module perfect_squares_generator (
    input  logic        clk,
    input  logic        reset,
    output logic [31:0] sqr_o
);

    // base holds the current root b, so sqr_r always equals b*b
    logic [31:0] base;
    logic [31:0] sqr_r;

    // (b+1)^2 = b^2 + 2b + 1, computed with one extra bit to detect overflow
    logic [32:0] next_sum;
    assign next_sum = {1'b0, sqr_r} + {base, 1'b0} + 33'd1;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            base  <= 32'd1;
            sqr_r <= 32'd1;
        end else begin
            base <= base + 32'd1;
            if (next_sum > 33'h0_FFFF_FFFF)
                sqr_r <= 32'hFFFF_FFFF;      // saturate
            else
                sqr_r <= next_sum[31:0];
        end
    end

    assign sqr_o = sqr_r;

endmodule
