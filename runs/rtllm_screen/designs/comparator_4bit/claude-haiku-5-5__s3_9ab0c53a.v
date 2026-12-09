module comparator_4bit (
    input  [3:0] A,
    input  [3:0] B,
    output       A_greater,
    output       A_equal,
    output       A_less
);

    // Subtraction A - B with a 5-bit result: bit 4 acts as the borrow indicator
    wire [4:0] diff;
    wire       borrow;
    wire       zero;

    assign diff   = {1'b0, A} - {1'b0, B};
    assign borrow = diff[4];                 // borrow set when A < B
    assign zero   = (diff[3:0] == 4'b0000);  // difference is zero when A == B

    assign A_less    = borrow;
    assign A_equal   = zero;
    assign A_greater = ~borrow & ~zero;

endmodule
