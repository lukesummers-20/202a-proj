module caesar_cipher (
    input  logic [7:0] input_char,
    input  logic [3:0] key,
    output logic [7:0] output_char
);

    // Character range checks
    logic is_upper;
    logic is_lower;

    assign is_upper = (input_char >= 8'd65) && (input_char <= 8'd90);   // 'A'..'Z'
    assign is_lower = (input_char >= 8'd97) && (input_char <= 8'd122);  // 'a'..'z'

    // Combinational Caesar shift
    integer idx;
    integer sh;

    always_comb begin
        idx = 0;
        sh  = 0;
        output_char = input_char;

        if (is_upper) begin
            idx = int'(input_char) - 65;              // 0..25
            sh  = (idx + int'(key)) % 26;             // modulo-26 wrap
            output_char = 8'(65 + sh);
        end
        else if (is_lower) begin
            idx = int'(input_char) - 97;              // 0..25
            sh  = (idx + int'(key)) % 26;             // modulo-26 wrap
            output_char = 8'(97 + sh);
        end
        else begin
            output_char = input_char;                 // non-alphabetic unchanged
        end
    end

endmodule
