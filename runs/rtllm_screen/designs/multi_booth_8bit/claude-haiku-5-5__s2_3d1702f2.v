module multi_booth_8bit (
    input              clk,
    input              reset,
    input      [7:0]   a,
    input      [7:0]   b,
    output reg [15:0]  p,
    output reg         rdy
);

    // 16-bit sign-extended operand registers
    reg [15:0] multiplier;     // sign-extended a
    reg [15:0] multiplicand;   // sign-extended b, shifted each cycle
    reg [4:0]  ctr;            // iteration counter (0..16)

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            multiplier   <= {{8{a[7]}}, a};
            multiplicand <= {{8{b[7]}}, b};
            p            <= 16'd0;
            ctr          <= 5'd0;
            rdy          <= 1'b0;
        end else begin
            if (ctr < 5'd16) begin
                // Accumulate the partial product for the current multiplier bit.
                // The MSB of the (signed) multiplier carries negative weight,
                // so its partial product is subtracted.
                if (multiplier[ctr]) begin
                    if (ctr == 5'd15)
                        p <= p - multiplicand;
                    else
                        p <= p + multiplicand;
                end

                // Shift the multiplicand left to align with the next bit
                multiplicand <= multiplicand << 1;

                // Advance the counter
                ctr <= ctr + 5'd1;

                // Multiplication completes after the final iteration
                if (ctr == 5'd15)
                    rdy <= 1'b1;
            end
        end
    end

endmodule
