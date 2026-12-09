module fixed_point_subtractor #(
    parameter Q = 8,    // Number of fractional bits
    parameter N = 16    // Total number of bits (integer + fractional), MSB is sign
)(
    input  wire [N-1:0] a,
    input  wire [N-1:0] b,
    output wire [N-1:0] c
);

    reg [N-1:0] res;

    reg         sign_a, sign_b;
    reg [N-2:0] mag_a, mag_b;
    reg [N-2:0] mag_r;
    reg         sign_r;
    reg [N-1:0] sum;

    always @(*) begin
        sign_a = a[N-1];
        sign_b = b[N-1];
        mag_a  = a[N-2:0];
        mag_b  = b[N-2:0];
        sum    = {N{1'b0}};

        if (sign_a == sign_b) begin
            // Same sign: subtract magnitudes
            if (mag_a >= mag_b) begin
                mag_r  = mag_a - mag_b;
                sign_r = sign_a;
            end else begin
                mag_r  = mag_b - mag_a;
                sign_r = ~sign_a;
            end
        end else begin
            // Different sign: magnitudes add, sign follows a
            sum    = {1'b0, mag_a} + {1'b0, mag_b};
            sign_r = sign_a;
            if (sum[N-1])
                mag_r = {(N-1){1'b1}};   // saturate on overflow
            else
                mag_r = sum[N-2:0];
        end

        // Zero handling: force sign bit to 0 for zero result
        if (mag_r == {(N-1){1'b0}})
            sign_r = 1'b0;

        res = {sign_r, mag_r};
    end

    assign c = res;

endmodule
