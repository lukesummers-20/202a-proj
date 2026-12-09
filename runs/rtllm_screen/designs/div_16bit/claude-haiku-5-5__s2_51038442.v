module div_16bit (
    input  wire [15:0] A,      // 16-bit dividend
    input  wire [7:0]  B,      // 8-bit divisor
    output reg  [15:0] result, // 16-bit quotient
    output reg  [15:0] odd     // 16-bit remainder
);

    reg [15:0] a_reg;
    reg [7:0]  b_reg;

    // Holds the partial remainder (9 bits: 8-bit remainder shifted left with one new dividend bit)
    reg [8:0]  rem;
    integer    i;

    // First combinational block: capture inputs
    always @(*) begin
        a_reg = A;
        b_reg = B;
    end

    // Second combinational block: long division
    always @(*) begin
        rem    = 9'd0;
        result = 16'd0;
        for (i = 15; i >= 0; i = i - 1) begin
            // Bring down the next dividend bit (concatenate remainder with next bit)
            rem = {rem[7:0], a_reg[i]};
            if (rem >= {1'b0, b_reg}) begin
                result[i] = 1'b1;
                rem       = rem - {1'b0, b_reg};
            end else begin
                result[i] = 1'b0;
            end
        end
        odd = {7'd0, rem};
    end

endmodule
