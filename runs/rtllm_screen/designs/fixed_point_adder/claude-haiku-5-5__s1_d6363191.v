module fixed_point_adder #(
    parameter Q = 8,   // Number of fractional bits (precision)
    parameter N = 16   // Total number of bits (integer + fractional), includes sign bit
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    // Internal result register
    reg [N-1:0] res;

    // Sign bits (MSB) and magnitudes (lower N-1 bits)
    wire         sign_a = a[N-1];
    wire         sign_b = b[N-1];
    wire [N-2:0] mag_a  = a[N-2:0];
    wire [N-2:0] mag_b  = b[N-2:0];

    reg [N-2:0] mag_r;
    reg         sign_r;

    always @(*) begin
        if (sign_a == sign_b) begin
            // Same signs: add absolute values, keep common sign.
            // Overflow beyond the N-1 magnitude bits is discarded (wrap-around),
            // the sign bit is preserved as the MSB of the result.
            mag_r  = mag_a + mag_b;
            sign_r = sign_a;
        end else begin
            // Different signs: subtract smaller magnitude from larger.
            // Result takes the sign of the operand with the larger magnitude.
            if (mag_a >= mag_b) begin
                mag_r  = mag_a - mag_b;
                sign_r = sign_a;
            end else begin
                mag_r  = mag_b - mag_a;
                sign_r = sign_b;
            end
        end
        // A zero result is never negative
        res = {(sign_r & (|mag_r)), mag_r};
    end

    assign c = res;

endmodule
