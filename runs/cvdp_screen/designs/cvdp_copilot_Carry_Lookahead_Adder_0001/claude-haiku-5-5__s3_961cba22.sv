module GP (
    input  wire i_A,
    input  wire i_B,
    input  wire i_Cin,
    output wire o_generate,
    output wire o_propagate,
    output wire o_Cout
);

    // Generate: carry is produced when both inputs are 1
    assign o_generate  = i_A & i_B;

    // Propagate: carry is passed through when either input is 1 (inclusive OR)
    assign o_propagate = i_A | i_B;

    // Carry-out: generated carry, or propagated carry-in
    assign o_Cout     = o_generate | (o_propagate & i_Cin);

endmodule
