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

    // Sign-magnitude representation: MSB is sign, lower N-1 bits are magnitude
    // (integer and fractional parts with Q fractional bits)
    wire             sign_a = a[N-1];
    wire             sign_b = b[N-1];
    wire [N-2:0]     mag_a  = a[N-2:0];
    wire [N-2:0]     mag_b  = b[N-2:0];

    // Wider sum for magnitude addition (used when signs differ)
    wire [N-1:0]     mag_sum = {1'b0, mag_a} + {1'b0, mag_b};
    localparam [N-2:0] MAX_MAG = {(N-1){1'b1}};

    always @(*) begin
        if (sign_a == sign_b) begin
            // Same sign: subtract magnitudes
            if (mag_a >= mag_b) begin
                // |a| >= |b| : result sign equals sign of a
                res = {sign_a, mag_a - mag_b};
            end else begin
                // |a| < |b| : result magnitude is |b|-|a|, sign flips
                res = {~sign_a, mag_b - mag_a};
            end
        end else begin
            // Different signs: a - b = a + (-b), magnitudes are added,
            // result takes the sign of a. Saturate on overflow.
            if (mag_sum[N-1]) begin
                res = {sign_a, MAX_MAG};
            end else begin
                res = {sign_a, mag_sum[N-2:0]};
            end
        end

        // Zero handling: force sign bit to 0 when magnitude is zero
        if (res[N-2:0] == {(N-1){1'b0}}) begin
            res[N-1] = 1'b0;
        end
    end

    assign c = res;

endmodule
