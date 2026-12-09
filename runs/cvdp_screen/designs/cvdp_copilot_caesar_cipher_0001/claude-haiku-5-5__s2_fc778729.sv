module caesar_cipher (
    input  wire [7:0] input_char,
    input  wire [3:0] key,
    output reg  [7:0] output_char
);

    wire is_upper = (input_char >= 8'd65) && (input_char <= 8'd90);
    wire is_lower = (input_char >= 8'd97) && (input_char <= 8'd122);

    // Offset within alphabet (0-25), shifted and wrapped modulo 26
    wire [4:0] upper_idx = input_char[4:0] - 5'd1;               // 'A' = 65 -> low 5 bits = 1
    wire [4:0] lower_idx = input_char[4:0] - 5'd1;               // 'a' = 97 -> low 5 bits = 1

    wire [5:0] upper_sum = {1'b0, upper_idx} + {2'b0, key};
    wire [5:0] lower_sum = {1'b0, lower_idx} + {2'b0, key};

    wire [5:0] upper_mod = (upper_sum >= 6'd26) ? (upper_sum - 6'd26) : upper_sum;
    wire [5:0] lower_mod = (lower_sum >= 6'd26) ? (lower_sum - 6'd26) : lower_sum;

    always @(*) begin
        if (is_upper)
            output_char = 8'd65 + {2'b0, upper_mod};
        else if (is_lower)
            output_char = 8'd97 + {2'b0, lower_mod};
        else
            output_char = input_char;
    end

endmodule
