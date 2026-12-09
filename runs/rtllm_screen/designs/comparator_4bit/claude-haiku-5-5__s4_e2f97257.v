module comparator_4bit (
    input  [3:0] A,
    input  [3:0] B,
    output       A_greater,
    output       A_equal,
    output       A_less
);

    // Subtraction A - B with 5-bit result to capture borrow
    wire [4:0] diff;
    wire       borrow;
    wire [3:0] sub_result;

    assign diff       = {1'b0, A} - {1'b0, B};
    assign borrow     = diff[4];          // borrow occurs when A < B
    assign sub_result = diff[3:0];

    assign A_less    = borrow;
    assign A_equal   = (sub_result == 4'b0000) & ~borrow;
    assign A_greater = ~borrow & (sub_result != 4'b0000);

endmodule
