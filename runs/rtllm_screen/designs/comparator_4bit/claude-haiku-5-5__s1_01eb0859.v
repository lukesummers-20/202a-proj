module comparator_4bit (
    input  [3:0] A,
    input  [3:0] B,
    output       A_greater,
    output       A_equal,
    output       A_less
);

    // Subtraction A - B with 5-bit result: bit 4 acts as borrow indicator
    wire [4:0] diff;
    wire [3:0] diff_bits;
    wire       borrow;

    assign diff      = {1'b0, A} - {1'b0, B};
    assign diff_bits = diff[3:0];
    assign borrow    = diff[4];

    // Mutually exclusive outputs
    assign A_less    = borrow;
    assign A_equal   = ~borrow & (diff_bits == 4'b0000);
    assign A_greater = ~borrow & (diff_bits != 4'b0000);

endmodule
