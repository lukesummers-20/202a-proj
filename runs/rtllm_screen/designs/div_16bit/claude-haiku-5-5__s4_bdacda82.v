module div_16bit (
    input  [15:0] A,       // 16-bit dividend
    input  [7:0]  B,       // 8-bit divisor
    output reg [15:0] result, // 16-bit quotient
    output reg [15:0] odd     // 16-bit remainder
);

    reg [15:0] a_reg;
    reg [7:0]  b_reg;

    // Block 1: latch the inputs into internal registers
    always @(*) begin
        a_reg = A;
        b_reg = B;
    end

    // Block 2: combinational long division (restoring algorithm)
    // The partial remainder is shifted left and the next dividend bit
    // is brought down (concatenated into the LSB). If the partial value
    // is >= divisor, the quotient bit is 1 and the difference becomes
    // the new remainder; otherwise the quotient bit is 0 and the
    // remainder is kept as-is.
    reg [8:0] rem;     // partial remainder (one extra bit for the shift)
    reg [8:0] temp;    // partial dividend window
    reg [15:0] q;
    integer i;

    always @(*) begin
        rem = 9'd0;
        q   = 16'd0;
        for (i = 15; i >= 0; i = i - 1) begin
            temp = {rem[7:0], a_reg[i]};   // concatenate remainder with next bit
            if (temp >= {1'b0, b_reg}) begin
                q[i] = 1'b1;
                rem  = temp - {1'b0, b_reg};
            end else begin
                q[i] = 1'b0;
                rem  = temp;
            end
        end
        result = q;
        odd    = {7'd0, rem};
    end

endmodule
