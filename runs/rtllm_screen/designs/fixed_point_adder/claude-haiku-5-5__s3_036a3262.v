module fixed_point_adder #(
    parameter Q = 8,   // Number of fractional bits
    parameter N = 16   // Total number of bits (integer + fractional), MSB is the sign bit
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    reg [N-1:0] res;

    wire         sa = a[N-1];
    wire         sb = b[N-1];
    wire [N-2:0] ma = a[N-2:0];   // magnitude of a
    wire [N-2:0] mb = b[N-2:0];   // magnitude of b

    always @(*) begin
        if (sa == sb) begin
            // Same sign: add magnitudes, keep common sign.
            // Overflow beyond N-1 magnitude bits is truncated (MSB handled by sign).
            res = {sa, (ma + mb)};
        end else begin
            // Different signs: subtract smaller magnitude from larger.
            if (ma == mb) begin
                // Result is zero: force positive zero
                res = {1'b0, {(N-1){1'b0}}};
            end else if (ma > mb) begin
                // |a| > |b|: result takes sign of a
                res = {sa, (ma - mb)};
            end else begin
                // |b| > |a|: result takes sign of b
                res = {sb, (mb - ma)};
            end
        end
    end

    assign c = res;

endmodule
