module caesar_cipher (
    input  wire [7:0] input_char,
    input  wire [3:0] key,
    output reg  [7:0] output_char
);

    localparam [7:0] UPPER_A = 8'd65;   // 'A'
    localparam [7:0] UPPER_Z = 8'd90;   // 'Z'
    localparam [7:0] LOWER_A = 8'd97;   // 'a'
    localparam [7:0] LOWER_Z = 8'd122;  // 'z'

    wire is_upper = (input_char >= UPPER_A) && (input_char <= UPPER_Z);
    wire is_lower = (input_char >= LOWER_A) && (input_char <= LOWER_Z);

    wire [4:0] upper_offset = {1'b0, input_char[7:0] - UPPER_A} ;
    wire [4:0] lower_offset = {1'b0, input_char[7:0] - LOWER_A};

    wire [5:0] upper_sum = {2'b0, upper_offset} + {2'b0, key};
    wire [5:0] lower_sum = {2'b0, lower_offset} + {2'b0, key};

    wire [4:0] upper_shifted = (upper_sum % 26);
    wire [4:0] lower_shifted = (lower_sum % 26);

    always @(*) begin
        if (is_upper)
            output_char = UPPER_A + {3'b0, upper_shifted};
        else if (is_lower)
            output_char = LOWER_A + {3'b0, lower_shifted};
        else
            output_char = input_char;
    end

endmodule
