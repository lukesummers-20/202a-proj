module right_shifter (
    input  wire clk,
    input  wire d,
    output reg  [7:0] q
);

    initial begin
        q = 8'b0;
    end

    always @(posedge clk) begin
        q <= (q >> 1);   // shift contents right by one bit
        q[7] <= d;       // insert new input bit into MSB (overrides bit 7 from the shift)
    end

endmodule
