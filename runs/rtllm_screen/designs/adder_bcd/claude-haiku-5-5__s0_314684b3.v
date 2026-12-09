module adder_bcd (
    input  wire [3:0] A,     // First BCD digit (0-9)
    input  wire [3:0] B,     // Second BCD digit (0-9)
    input  wire       Cin,   // Carry-in
    output wire [3:0] Sum,   // Corrected BCD sum digit (0-9)
    output wire       Cout   // Decimal carry-out
);

    // Binary addition of A, B, and Cin (range 0..19, needs 5 bits)
    wire [4:0] bin_sum;
    assign bin_sum = A + B + Cin;

    // Carry-out is generated when the binary sum exceeds 9
    assign Cout = (bin_sum > 5'd9);

    // BCD correction: add 6 (0110) when the sum exceeds 9
    wire [4:0] corrected_sum;
    assign corrected_sum = Cout ? (bin_sum + 5'd6) : bin_sum;

    // Lower 4 bits form the BCD digit
    assign Sum = corrected_sum[3:0];

endmodule
