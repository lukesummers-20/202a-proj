module gf_multiplier (
    input  logic [3:0] A,       // Multiplicand
    input  logic [3:0] B,       // Multiplier
    output logic [3:0] result   // Product in GF(2^4) with x^4 + x + 1
);

    // Irreducible polynomial x^4 + x + 1
    localparam logic [4:0] IRRED_POLY = 5'b10011;

    // Internal registers
    logic [3:0] multiplicand;   // Holds the shifted/reduced multiplicand
    logic [3:0] partial_result; // Intermediate result accumulator
    logic [4:0] shifted;        // Multiplicand shifted left by 1 (5 bits to capture overflow)

    integer i;

    always_comb begin
        // Step 1: Initialize
        partial_result = 4'b0000;
        multiplicand   = A;

        // Step 2: Iterate over each bit of B from LSB to MSB
        for (i = 0; i < 4; i = i + 1) begin
            // Conditionally accumulate multiplicand into result
            if (B[i]) begin
                partial_result = partial_result ^ multiplicand;
            end

            // Shift multiplicand left by 1 bit
            shifted = {multiplicand, 1'b0};

            // Polynomial reduction if overflow (MSB set after shift)
            if (shifted[4]) begin
                shifted = shifted ^ IRRED_POLY;
            end

            // Store reduced multiplicand (lower 4 bits; bit 4 is zero after reduction)
            multiplicand = shifted[3:0];
        end

        // Step 4: Output final result
        result = partial_result;
    end

endmodule
