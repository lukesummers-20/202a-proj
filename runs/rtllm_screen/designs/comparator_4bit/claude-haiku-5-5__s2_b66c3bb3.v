module comparator_4bit (
    input  [3:0] A,
    input  [3:0] B,
    output       A_greater,
    output       A_equal,
    output       A_less
);

    // Subtraction A - B using a 5-bit result so that bit 4 holds the borrow
    wire [4:0] diff;
    wire       borrow;
    wire [3:0] result;

    assign diff   = {1'b0, A} - {1'b0, B};
    assign borrow = diff[4];          // borrow set when A < B
    assign result = diff[3:0];

    // Mutually exclusive outputs
    assign A_less    = borrow;
    assign A_equal   = (~borrow) & (result == 4'b0000);
    assign A_greater = (~borrow) & (result != 4'b0000);

endmodule
