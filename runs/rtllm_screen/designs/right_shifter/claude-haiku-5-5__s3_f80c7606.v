module right_shifter (
    input  wire       clk,
    input  wire       d,
    output reg  [7:0] q
);

    // Initialize the register to 0
    initial begin
        q = 8'b0;
    end

    always @(posedge clk) begin
        q <= (q >> 1);   // Right-shift the register by one bit
        q[7] <= d;       // Insert the new input bit into the MSB
    end

endmodule
