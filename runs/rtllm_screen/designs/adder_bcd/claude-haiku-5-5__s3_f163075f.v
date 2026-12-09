module adder_bcd (
    input  [3:0] A,
    input  [3:0] B,
    input        Cin,
    output [3:0] Sum,
    output       Cout
);

    wire [4:0] bin_sum;
    wire       correction;
    wire [4:0] corrected;

    // Binary addition of A, B, and Cin
    assign bin_sum = A + B + Cin;

    // Correction needed when binary sum exceeds 9
    assign correction = (bin_sum > 5'd9);

    // Add 6 (0110) when correction is required
    assign corrected = bin_sum + (correction ? 5'd6 : 5'd0);

    assign Sum  = corrected[3:0];
    assign Cout = correction;

endmodule
