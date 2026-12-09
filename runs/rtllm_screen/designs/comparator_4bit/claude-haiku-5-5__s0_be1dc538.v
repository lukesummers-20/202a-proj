module comparator_4bit (
    input  wire [3:0] A,
    input  wire [3:0] B,
    output wire       A_greater,
    output wire       A_equal,
    output wire       A_less
);

    // Subtraction with borrow detection: {borrow, diff} = A - B (5-bit result)
    wire [4:0] diff_ext;
    wire       borrow;
    wire [3:0] diff;

    assign diff_ext = {1'b0, A} - {1'b0, B};
    assign borrow   = diff_ext[4];   // borrow occurs when A < B
    assign diff     = diff_ext[3:0];

    // Mutually exclusive outputs
    assign A_less    = borrow;
    assign A_equal   = (diff == 4'b0000);
    assign A_greater = ~borrow & (diff != 4'b0000);

endmodule
