module fixed_point_adder #(
    parameter Q = 8,   // Number of fractional bits (precision)
    parameter N = 16   // Total number of bits (integer + fractional), sign-magnitude format
)(
    input  wire [N-1:0] a,   // First operand  (MSB = sign, remaining N-1 bits = magnitude)
    input  wire [N-1:0] b,   // Second operand (MSB = sign, remaining N-1 bits = magnitude)
    output wire [N-1:0] c    // Result of fixed-point addition
);

    // Internal result register
    reg [N-1:0] res;

    // Sign and magnitude fields
    wire         sa  = a[N-1];
    wire         sb  = b[N-1];
    wire [N-2:0] ma  = a[N-2:0];
    wire [N-2:0] mb  = b[N-2:0];

    // Magnitude sum with one extra bit to observe overflow (carry out)
    wire [N-1:0] sum_mag = {1'b0, ma} + {1'b0, mb};
    wire         ovf     = sum_mag[N-1];

    always @(*) begin
        if (sa == sb) begin
            // Same signs: add absolute values, keep the common sign bit
            if (ovf)
                res = {sa, {(N-1){1'b1}}};          // Saturate on overflow
            else
                res = {sa, sum_mag[N-2:0]};
        end else begin
            // Different signs: subtract smaller magnitude from larger
            if (ma == mb) begin
                res = {N{1'b0}};                    // Zero result is positive zero
            end else if (ma > mb) begin
                res = {sa, ma - mb};                // Sign follows the larger-magnitude operand
            end else begin
                res = {sb, mb - ma};
            end
        end
    end

    assign c = res;

endmodule
