module gf_multiplier (
    input  logic [3:0] A,       // Multiplicand
    input  logic [3:0] B,       // Multiplier
    output logic [3:0] result   // GF(2^4) product
);

    // Irreducible polynomial x^4 + x + 1
    localparam logic [4:0] IRREDUCIBLE_POLY = 5'b10011;

    always_comb begin
        logic [3:0] multiplicand;
        logic [3:0] res;
        logic [4:0] shifted;

        // Step 1: initialize
        res          = 4'b0000;
        multiplicand = A;

        // Step 2/3: iterate over each bit of B, LSB first
        for (int i = 0; i < 4; i++) begin
            // Conditionally accumulate the multiplicand into the result
            if (B[i]) begin
                res = res ^ multiplicand;
            end

            // Shift multiplicand left by one bit (kept in 5 bits to detect overflow)
            shifted = {multiplicand, 1'b0};

            // Polynomial reduction if the degree-4 term was produced
            if (shifted[4]) begin
                shifted = shifted ^ IRREDUCIBLE_POLY;
            end

            multiplicand = shifted[3:0];
        end

        // Step 4: return final result
        result = res;
    end

endmodule
