module gf_multiplier (
    input  logic [3:0] A,       // Multiplicand
    input  logic [3:0] B,       // Multiplier
    output logic [3:0] result   // GF(2^4) product
);

    // Irreducible polynomial x^4 + x + 1 = 5'b10011
    localparam logic [4:0] IRRED_POLY = 5'b10011;

    // Internal registers
    logic [3:0] multiplicand;   // Holds the shifted/reduced multiplicand
    logic [3:0] acc;            // Intermediate / final result
    logic [4:0] shifted;        // 5-bit temporary for overflow detection

    integer i;

    always_comb begin
        // 1. Initialize
        acc          = 4'b0000;
        multiplicand = A;

        // 2. Process each bit of B from LSB to MSB
        for (i = 0; i < 4; i = i + 1) begin
            // Conditionally accumulate the multiplicand
            if (B[i])
                acc = acc ^ multiplicand;

            // Shift multiplicand left by one bit
            shifted = {multiplicand, 1'b0};

            // Polynomial reduction if overflow (MSB set after shift)
            if (shifted[4])
                shifted = shifted ^ IRRED_POLY;

            // Keep the lower 4 bits as the reduced multiplicand
            multiplicand = shifted[3:0];
        end

        // 3. Output final result
        result = acc;
    end

endmodule
