module caesar_cipher (
    input  logic [7:0] input_char,
    input  logic [3:0] key,
    output logic [7:0] output_char
);

    logic       is_upper;
    logic       is_lower;
    logic [7:0] base;
    logic [7:0] offset;
    logic [7:0] shifted;

    always_comb begin
        is_upper = (input_char >= 8'd65)  && (input_char <= 8'd90);   // 'A'..'Z'
        is_lower = (input_char >= 8'd97)  && (input_char <= 8'd122);  // 'a'..'z'

        base     = is_lower ? 8'd97 : 8'd65;
        offset   = input_char - base;                 // valid only for letters
        shifted  = (offset + {4'b0, key}) % 8'd26;    // modulo-26 wrap

        if (is_upper || is_lower)
            output_char = base + shifted;
        else
            output_char = input_char;                 // non-alphabetic unchanged
    end

endmodule
