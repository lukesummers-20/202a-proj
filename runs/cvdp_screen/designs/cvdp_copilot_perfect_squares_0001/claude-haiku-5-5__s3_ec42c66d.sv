module perfect_squares_generator (
    input  logic        clk,
    input  logic        reset,   // asynchronous, active-high
    output logic [31:0] sqr_o
);

    localparam logic [31:0] SQR_MAX = 32'hFFFF_FFFF;

    // Internal base counter: sqr_o always equals base^2 (until saturation)
    logic [31:0] base;

    // Incremental step: (base+1)^2 = base^2 + 2*base + 1
    logic [32:0] step;
    logic [33:0] sum;

    always_comb begin
        step = {base, 1'b0} + 33'd1;          // 2*base + 1
        sum  = {1'b0, sqr_o} + {1'b0, step};  // candidate next square
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            base  <= 32'd1;
            sqr_o <= 32'd1;
        end else if (sqr_o != SQR_MAX) begin
            if (sum > {2'b0, SQR_MAX}) begin
                // Overflow protection: saturate at 32'hFFFFFFFF
                sqr_o <= SQR_MAX;
            end else begin
                sqr_o <= sum[31:0];
                base  <= base + 32'd1;
            end
        end
    end

endmodule
