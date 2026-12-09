module caesar_cipher (
    input  logic [7:0] input_char,
    input  logic [3:0] key,
    output logic [7:0] output_char
);

    logic        is_upper;
    logic        is_lower;
    logic [7:0]  base;
    logic [7:0]  idx;
    logic [5:0]  shifted;

    always_comb begin
        is_upper = (input_char >= 8'd65)  && (input_char <= 8'd90);   // 'A'..'Z'
        is_lower = (input_char >= 8'd97)  && (input_char <= 8'd122);  // 'a'..'z'
        base     = is_lower ? 8'd97 : 8'd65;
        idx      = input_char - base;                                 // 0..25 for letters
        shifted  = idx[5:0] + {2'b00, key};                           // max 25 + 15 = 40

        if (shifted >= 6'd26)
            shifted = shifted - 6'd26;                                // modulo 26 (single wrap suffices)

        if (is_upper || is_lower)
            output_char = base + {2'b00, shifted[4:0]};
        else
            output_char = input_char;
    end

endmodule
