module gf_multiplier (
    input  logic [3:0] A,       // Multiplicand
    input  logic [3:0] B,       // Multiplier
    output logic [3:0] result   // Product in GF(2^4) modulo x^4 + x + 1
);

    // Irreducible polynomial x^4 + x + 1
    localparam logic [4:0] IRREDUCIBLE_POLY = 5'b10011;

    // Internal registers
    logic [3:0] multiplicand;   // Holds the shifted/reduced multiplicand
    logic [3:0] partial_result; // Holds the intermediate result
    logic [4:0] shifted;        // 5-bit temporary for shift and reduction

    integer i;

    always_comb begin
        // Step 1: Initialize
        partial_result = 4'b0000;
        multiplicand   = A;
        shifted        = 5'b00000;

        // Step 2: Iterate over each bit of B from LSB to MSB
        for (i = 0; i < 4; i = i + 1) begin
            // Conditionally XOR multiplicand into result
            if (B[i]) begin
                partial_result = partial_result ^ multiplicand;
            end

            // Shift multiplicand left by 1 bit
            shifted = {1'b0, multiplicand} << 1;

            // Polynomial reduction if overflow (MSB set after shift)
            if (shifted[4]) begin
                shifted = shifted ^ IRREDUCIBLE_POLY;
            end

            multiplicand = shifted[3:0];
        end

        result = partial_result;
    end

endmodule
