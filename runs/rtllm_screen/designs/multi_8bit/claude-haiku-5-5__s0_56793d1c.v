module multi_8bit (
    input  [7:0]  A,
    input  [7:0]  B,
    output [15:0] product
);

    // Combinational shift-and-add multiplier
    reg [15:0] product_reg;
    reg [15:0] multiplicand;
    integer    i;

    always @(*) begin
        product_reg  = 16'd0;
        multiplicand = {8'd0, A};
        for (i = 0; i < 8; i = i + 1) begin
            if (B[i])
                product_reg = product_reg + multiplicand;
            multiplicand = multiplicand << 1;
        end
    end

    assign product = product_reg;

endmodule
