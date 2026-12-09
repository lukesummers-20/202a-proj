module fixed_point_subtractor #(
    parameter Q = 8,   // Number of fractional bits
    parameter N = 16   // Total number of bits (integer + fractional), including sign bit
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    // Internal result register
    reg [N-1:0] res;

    // Sign-magnitude format: MSB is sign (1 = negative), lower N-1 bits are magnitude
    wire          sa     = a[N-1];
    wire          sb_eff = ~b[N-1];      // sign of (-b), since a - b = a + (-b)
    wire [N-2:0]  ma     = a[N-2:0];
    wire [N-2:0]  mb     = b[N-2:0];

    reg  [N-1:0]  sum;
    reg  [N-2:0]  diff;

    always @(*) begin
        sum  = {N{1'b0}};
        diff = {(N-1){1'b0}};

        if (sa == sb_eff) begin
            // Same effective sign: add magnitudes, keep common sign
            sum = {1'b0, ma} + {1'b0, mb};
            res = {sa, sum[N-2:0]};
        end else begin
            // Different effective signs: subtract magnitudes
            if (ma >= mb) begin
                diff = ma - mb;
                res  = {sa, diff};          // sign follows operand a
            end else begin
                diff = mb - ma;
                res  = {sb_eff, diff};      // sign follows operand (-b)
            end
        end

        // Zero handling: force sign bit to 0 when magnitude is zero
        if (res[N-2:0] == {(N-1){1'b0}})
            res[N-1] = 1'b0;
    end

    assign c = res;

endmodule
