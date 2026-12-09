module fixed_point_adder #(
    parameter Q = 8,   // Number of fractional bits
    parameter N = 16   // Total number of bits (integer + fractional), includes sign bit
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    // Internal result register
    reg [N-1:0] res;

    // Magnitude fields (N-1 bits each, MSB is the sign bit)
    wire [N-2:0] a_mag = a[N-2:0];
    wire [N-2:0] b_mag = b[N-2:0];
    wire         a_sgn = a[N-1];
    wire         b_sgn = b[N-1];

    reg [N:0]    sum;   // Wide sum used for overflow (carry) detection

    always @(*) begin
        sum = {(N+1){1'b0}};
        res = {N{1'b0}};

        if (a_sgn == b_sgn) begin
            // Same sign: add magnitudes, keep the common sign
            sum = {1'b0, a_mag} + {1'b0, b_mag};
            if (sum[N-1]) begin
                // Magnitude overflow: saturate to the largest magnitude
                res = {a_sgn, {(N-1){1'b1}}};
            end else begin
                res = {a_sgn, sum[N-2:0]};
            end
        end else begin
            // Different signs: subtract smaller magnitude from larger one
            if (a_mag > b_mag) begin
                // Result takes the sign of the larger-magnitude operand (a)
                res = {a_sgn, a_mag - b_mag};
            end else if (b_mag > a_mag) begin
                // Result takes the sign of the larger-magnitude operand (b)
                res = {b_sgn, b_mag - a_mag};
            end else begin
                // Equal magnitudes: result is zero, sign bit cleared
                res = {N{1'b0}};
            end
        end
    end

    assign c = res;

endmodule
