module fixed_point_adder #(
    parameter Q = 8,   // Number of fractional bits (precision)
    parameter N = 16   // Total number of bits (integer + fractional), MSB is the sign bit
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    // Internal result register
    reg [N-1:0] res;

    // Sign and magnitude decomposition (sign-magnitude representation)
    wire          sign_a = a[N-1];
    wire          sign_b = b[N-1];
    wire [N-2:0]  mag_a  = a[N-2:0];
    wire [N-2:0]  mag_b  = b[N-2:0];

    // Magnitude sum with extra carry bit for overflow detection
    reg [N-1:0]   mag_sum;
    reg [N-2:0]   mag_diff;
    reg [N-2:0]   max_mag;

    always @(*) begin
        mag_sum  = {N{1'b0}};
        mag_diff = {(N-1){1'b0}};
        max_mag  = {(N-1){1'b1}};

        if (sign_a == sign_b) begin
            // Same signs: add absolute values, keep common sign
            mag_sum = {1'b0, mag_a} + {1'b0, mag_b};
            if (mag_sum[N-1]) begin
                // Magnitude overflow: saturate to largest magnitude
                res = {sign_a, max_mag};
            end else begin
                res = {sign_a, mag_sum[N-2:0]};
            end
        end else begin
            // Different signs: subtract smaller magnitude from larger
            if (mag_a >= mag_b) begin
                mag_diff = mag_a - mag_b;
                // Result takes the sign of the larger-magnitude operand (a);
                // a zero result is always non-negative.
                if (mag_diff == {(N-1){1'b0}})
                    res = {1'b0, mag_diff};
                else
                    res = {sign_a, mag_diff};
            end else begin
                mag_diff = mag_b - mag_a;
                // Result takes the sign of the larger-magnitude operand (b)
                res = {sign_b, mag_diff};
            end
        end
    end

    assign c = res;

endmodule
