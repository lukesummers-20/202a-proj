module gf_multiplier (
    input  logic [3:0] A,       // Multiplicand
    input  logic [3:0] B,       // Multiplier
    output logic [3:0] result   // Product in GF(2^4) mod x^4 + x + 1
);

    // Irreducible polynomial x^4 + x + 1
    localparam logic [4:0] IRR_POLY = 5'b10011;

    always_comb begin : gf_mult_comb
        logic [3:0] multiplicand;   // internal register holding the shifted multiplicand
        logic [3:0] acc;            // internal register holding the intermediate result
        logic [4:0] shifted;        // 5-bit shifted value used for overflow detection

        acc          = 4'b0000;
        multiplicand = A;

        for (int i = 0; i < 4; i++) begin
            // Conditionally accumulate the multiplicand (XOR addition in GF(2))
            if (B[i])
                acc = acc ^ multiplicand;

            // Shift multiplicand left by one bit
            shifted = {multiplicand, 1'b0};

            // Polynomial reduction if overflow (MSB set after shift)
            if (shifted[4])
                multiplicand = shifted[3:0] ^ IRR_POLY[3:0];
            else
                multiplicand = shifted[3:0];
        end

        result = acc;
    end

endmodule
