module multi_pipe_8bit (
    input              clk,
    input              rst_n,
    input              mul_en_in,
    input      [7:0]   mul_a,
    input      [7:0]   mul_b,
    output             mul_en_out,
    output     [15:0]  mul_out
);

    // Pipeline enable shift register (3 stages to match data latency)
    reg [2:0] mul_en_out_reg;

    // Stage 1: input registers
    reg [7:0] mul_a_reg;
    reg [7:0] mul_b_reg;

    // Stage 2: partial products and partial sums
    wire [15:0] temp0, temp1, temp2, temp3, temp4, temp5, temp6, temp7;
    reg  [15:0] sum0;   // sum of partial products 0..3
    reg  [15:0] sum1;   // sum of partial products 4..7

    // Stage 3: final product
    reg [15:0] mul_out_reg;

    // Enable pipeline
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_en_out_reg <= 3'b000;
        else
            mul_en_out_reg <= {mul_en_out_reg[1:0], mul_en_in};
    end

    assign mul_en_out = mul_en_out_reg[2];

    // Input registers, updated only when input enable is active
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mul_a_reg <= 8'd0;
            mul_b_reg <= 8'd0;
        end
        else if (mul_en_in) begin
            mul_a_reg <= mul_a;
            mul_b_reg <= mul_b;
        end
    end

    // Partial product generation: shifted multiplicand selected by multiplier bits
    assign temp0 = mul_b_reg[0] ? {8'd0, mul_a_reg}          : 16'd0;
    assign temp1 = mul_b_reg[1] ? {7'd0, mul_a_reg, 1'b0}    : 16'd0;
    assign temp2 = mul_b_reg[2] ? {6'd0, mul_a_reg, 2'b0}    : 16'd0;
    assign temp3 = mul_b_reg[3] ? {5'd0, mul_a_reg, 3'b0}    : 16'd0;
    assign temp4 = mul_b_reg[4] ? {4'd0, mul_a_reg, 4'b0}    : 16'd0;
    assign temp5 = mul_b_reg[5] ? {3'd0, mul_a_reg, 5'b0}    : 16'd0;
    assign temp6 = mul_b_reg[6] ? {2'd0, mul_a_reg, 6'b0}    : 16'd0;
    assign temp7 = mul_b_reg[7] ? {1'd0, mul_a_reg, 7'b0}    : 16'd0;

    // Partial sum calculation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum0 <= 16'd0;
            sum1 <= 16'd0;
        end
        else begin
            sum0 <= temp0 + temp1 + temp2 + temp3;
            sum1 <= temp4 + temp5 + temp6 + temp7;
        end
    end

    // Final product calculation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_out_reg <= 16'd0;
        else
            mul_out_reg <= sum0 + sum1;
    end

    // Output assignment
    assign mul_out = mul_en_out ? mul_out_reg : 16'd0;

endmodule
