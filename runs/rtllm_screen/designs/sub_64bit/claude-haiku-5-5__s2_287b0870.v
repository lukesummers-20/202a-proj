module sub_64bit (
    input  wire [63:0] A,
    input  wire [63:0] B,
    output wire [63:0] result,
    output wire        overflow
);

    // Two's complement subtraction
    assign result = A - B;

    // Signed overflow detection for subtraction (A - B):
    // Overflow occurs when operands have different signs and
    // the result's sign differs from A's sign.
    //   - Positive A, negative B, negative result  -> positive overflow
    //   - Negative A, positive B, positive result  -> negative overflow
    assign overflow = (A[63] ^ B[63]) & (A[63] ^ result[63]);

endmodule
