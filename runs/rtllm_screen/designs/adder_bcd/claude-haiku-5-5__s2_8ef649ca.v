module adder_bcd (
    input  [3:0] A,
    input  [3:0] B,
    input        Cin,
    output [3:0] Sum,
    output       Cout
);

    // Binary sum of A, B, and Cin (range 0..19, needs 5 bits)
    wire [4:0] bin_sum;
    assign bin_sum = {1'b0, A} + {1'b0, B} + {4'b0, Cin};

    // Correction is needed when the binary sum exceeds 9
    wire correction;
    assign correction = (bin_sum > 5'd9);

    // Add 6 (0110) when correction is required
    wire [4:0] final_sum;
    assign final_sum = correction ? (bin_sum + 5'd6) : bin_sum;

    assign Sum  = final_sum[3:0];
    assign Cout = correction;

endmodule
