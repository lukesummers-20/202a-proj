module sub_64bit (
    input  wire [63:0] A,
    input  wire [63:0] B,
    output wire [63:0] result,
    output wire        overflow
);

    // Two's complement subtraction: A - B = A + (~B) + 1
    assign result = A - B;

    // Sign bits
    wire sign_A = A[63];
    wire sign_B = B[63];
    wire sign_R = result[63];

    // Overflow for signed subtraction:
    // Positive - Negative = Negative (positive overflow)
    // Negative - Positive = Positive (negative overflow)
    assign overflow = (~sign_A & sign_B & sign_R) |
                      ( sign_A & ~sign_B & ~sign_R);

endmodule
