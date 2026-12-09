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

    // Carry-out is asserted when the binary sum exceeds 9
    wire correction;
    assign correction = (bin_sum > 5'd9);

    // Apply +6 correction when needed and extract BCD digit
    wire [4:0] corrected_sum;
    assign corrected_sum = correction ? (bin_sum + 5'd6) : bin_sum;

    assign Sum  = corrected_sum[3:0];
    assign Cout = correction;

endmodule
