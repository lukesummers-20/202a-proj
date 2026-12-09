module adder_bcd (
    input  [3:0] A,
    input  [3:0] B,
    input        Cin,
    output [3:0] Sum,
    output       Cout
);

    // Binary addition of A, B, and Cin (range 0..19)
    wire [4:0] bin_sum;
    assign bin_sum = A + B + Cin;

    // Correction condition: binary sum exceeds 9
    wire correct;
    assign correct = (bin_sum > 5'd9);

    // Add 6 (0110) when correction is needed, keep lower 4 bits
    wire [4:0] corrected_sum;
    assign corrected_sum = correct ? (bin_sum + 5'd6) : bin_sum;

    assign Sum  = corrected_sum[3:0];
    assign Cout = correct;

endmodule
