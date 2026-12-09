module fixed_point_subtractor #(
    parameter Q = 8,   // Number of fractional bits
    parameter N = 16   // Total number of bits (integer + fractional), sign-magnitude format
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    reg [N-1:0] res;

    wire         sa   = a[N-1];
    wire         sb   = b[N-1];
    wire [N-2:0] ma   = a[N-2:0];
    wire [N-2:0] mb   = b[N-2:0];

    reg  [N-2:0] mag;
    reg          sign;
    reg  [N-1:0] sum_tmp;

    always @(*) begin
        mag      = {(N-1){1'b0}};
        sign     = 1'b0;
        sum_tmp  = {N{1'b0}};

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
            // Different signs: a - b = a + |b| (when a>=0, b<0) or -(|a| + b) (when a<0, b>=0)
            // Magnitudes are added; sign follows a.
            sum_tmp = {1'b0, ma} + {1'b0, mb};
            if (sum_tmp[N-1]) begin
                // Overflow of magnitude field: saturate
                mag = {(N-1){1'b1}};
            end else begin
                mag = sum_tmp[N-2:0];
            end
            sign = sa;
        end

        // Zero handling: force sign bit to 0 when the result is zero
        if (mag == {(N-1){1'b0}})
            sign = 1'b0;

        res = {sign, mag};
    end

    assign c = res;

endmodule
