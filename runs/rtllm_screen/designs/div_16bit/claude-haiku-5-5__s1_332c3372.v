module div_16bit (
    input  wire [15:0] A,       // 16-bit dividend
    input  wire [7:0]  B,       // 8-bit divisor
    output reg  [15:0] result,  // 16-bit quotient
    output reg  [15:0] odd      // 16-bit remainder
);

    reg [15:0] a_reg;
    reg [7:0]  b_reg;

    // Block 1: latch inputs into internal registers
    always @(*) begin
        a_reg = A;
        b_reg = B;
    end

    // Block 2: combinational long (restoring) division
    integer i;
    reg [8:0] rem;       // partial remainder (one extra bit for the shifted-in dividend bit)
    reg [8:0] shifted;
    reg [15:0] q;

    always @(*) begin
        rem = 9'd0;
        q   = 16'd0;
        for (i = 15; i >= 0; i = i - 1) begin
            // Bring down the next dividend bit: remainder concatenated with dividend bit
            shifted = {rem[7:0], a_reg[i]};
            if (shifted >= {1'b0, b_reg}) begin
                q[i] = 1'b1;
                rem  = shifted - {1'b0, b_reg};
            end else begin
                q[i] = 1'b0;
                rem  = shifted;
            end
        end
        result = q;
        odd    = {7'd0, rem};
    end

endmodule
