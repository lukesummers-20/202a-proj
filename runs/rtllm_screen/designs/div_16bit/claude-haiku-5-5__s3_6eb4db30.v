module div_16bit (
    input  wire [15:0] A,      // 16-bit dividend
    input  wire [7:0]  B,      // 8-bit divisor
    output reg  [15:0] result, // 16-bit quotient
    output reg  [15:0] odd     // 16-bit remainder (upper bits zero)
);

    reg [15:0] a_reg;
    reg [7:0]  b_reg;

    // Register the inputs
    always @(*) begin
        a_reg = A;
        b_reg = B;
    end

    // Combinational restoring long division
    reg [8:0] rem;   // partial remainder, 9 bits to hold shifted value
    integer   i;

    always @(*) begin
        rem    = 9'd0;
        result = 16'd0;
        for (i = 15; i >= 0; i = i - 1) begin
            // Bring down the next dividend bit (shift partial remainder left)
            rem = {rem[7:0], a_reg[i]};
            if (rem >= {1'b0, b_reg}) begin
                result[i] = 1'b1;
                rem       = rem - {1'b0, b_reg};
            end else begin
                result[i] = 1'b0;
            end
        end
        odd = {8'd0, rem[7:0]};
    end

endmodule
