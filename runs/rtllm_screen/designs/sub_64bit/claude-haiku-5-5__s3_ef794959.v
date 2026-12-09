module sub_64bit (
    input  wire [63:0] A,
    input  wire [63:0] B,
    output wire [63:0] result,
    output wire        overflow
);

    // Binary subtraction
    assign result = A - B;

    // Sign bits
    wire sign_A   = A[63];
    wire sign_B   = B[63];
    wire sign_res = result[63];

    // Positive overflow: positive A - negative B gives negative result
    // Negative overflow: negative A - positive B gives positive result
    wire pos_overflow = ( ~sign_A) &  sign_B & sign_res;
    wire neg_overflow =  sign_A  & (~sign_B) & (~sign_res);

    assign overflow = pos_overflow | neg_overflow;

endmodule
