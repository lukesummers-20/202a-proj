module sub_64bit (
    input  [63:0] A,
    input  [63:0] B,
    output [63:0] result,
    output        overflow
);

    // Two's complement subtraction: A - B = A + (~B) + 1
    assign result = A - B;

    // Signed overflow detection for subtraction:
    // Overflow occurs when operands have different sign bits (A[63] != B[63])
    // and the result's sign bit differs from A's sign bit.
    //  - Positive - Negative = Negative  -> overflow
    //  - Negative - Positive = Positive  -> overflow
    assign overflow = (A[63] ^ B[63]) & (A[63] ^ result[63]);

endmodule
