module div_16bit (
    input  wire [15:0] A,       // 16-bit dividend
    input  wire [7:0]  B,       // 8-bit divisor
    output reg  [15:0] result,  // 16-bit quotient
    output reg  [15:0] odd      // 16-bit remainder
);

    reg [15:0] a_reg;
    reg [7:0]  b_reg;

    reg [8:0]  rem;    // partial remainder window (9 bits: remainder shifted with next dividend bit)
    reg [8:0]  temp;   // current window: {previous remainder, next dividend bit}
    integer    i;

    // First combinational block: latch inputs
    always @(*) begin
        a_reg = A;
        b_reg = B;
    end

    // Second combinational block: restoring long division
    always @(*) begin
        rem    = 9'd0;
        result = 16'd0;

        for (i = 15; i >= 0; i = i - 1) begin
            // Bring down the next dividend bit to the partial remainder
            temp = {rem[7:0], a_reg[i]};

            if (temp >= {1'b0, b_reg}) begin
                // Dividend window is >= divisor: quotient bit = 1, remainder = difference
                result[i] = 1'b1;
                rem       = temp - {1'b0, b_reg};
            end else begin
                // Dividend window is smaller: quotient bit = 0, keep window as remainder
                result[i] = 1'b0;
                rem       = temp;
            end
        end

        odd = {8'd0, rem[7:0]};
    end

endmodule
