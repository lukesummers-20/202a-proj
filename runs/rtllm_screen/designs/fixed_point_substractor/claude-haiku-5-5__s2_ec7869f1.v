module fixed_point_subtractor #(
    parameter Q = 8,   // Number of fractional bits
    parameter N = 16   // Total number of bits (integer + fractional), MSB is sign
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    reg [N-1:0] res;

    reg         sa, sb;
    reg [N-2:0] ma, mb;
    reg [N-2:0] mag;
    reg         sign;

    always @(*) begin
        sa = a[N-1];
        sb = b[N-1];
        ma = a[N-2:0];
        mb = b[N-2:0];

        if (sa == sb) begin
            // Same sign: subtract magnitudes
            if (ma >= mb) begin
                mag  = ma - mb;
                sign = sa;
            end else begin
                mag  = mb - ma;
                sign = ~sa;
            end
        end else begin
            // Different sign: a - b = a + |b| (for a>=0) or -(|a| + |b|) (for a<0)
            // Magnitudes are added, result takes the sign of a
            mag  = ma + mb;
            sign = sa;
        end

        // Handle zero: sign bit forced to 0
        if (mag == {(N-1){1'b0}})
            sign = 1'b0;

        res = {sign, mag};
    end

    assign c = res;

endmodule
