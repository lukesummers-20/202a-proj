module multi_pipe_8bit (
    input         clk,        // Clock signal
    input         rst_n,      // Active-low reset
    input         mul_en_in,  // Input enable
    input  [7:0]  mul_a,      // Multiplicand
    input  [7:0]  mul_b,      // Multiplier
    output        mul_en_out, // Output enable (valid product)
    output [15:0] mul_out     // Product
);

    // Enable pipeline: 3 stages to match the data latency
    reg [2:0] mul_en_out_reg;

    // Input registers
    reg [7:0] mul_a_reg;
    reg [7:0] mul_b_reg;

    // Partial products: temp[i] = mul_b_reg[i] ? (mul_a_reg << i) : 0
    wire [15:0] temp [0:7];

    genvar i;
    generate
        for (i = 0; i < 8; i = i + 1) begin : gen_pp
            assign temp[i] = mul_b_reg[i] ? ({8'b0, mul_a_reg} << i) : 16'd0;
        end
    endgenerate

    // Partial sums (grouped: low four rows and high four rows)
    reg [15:0] sum_lo;
    reg [15:0] sum_hi;

    // Final accumulated product
    reg [15:0] mul_out_reg;

    // Enable pipeline
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_en_out_reg <= 3'b000;
        else
            mul_en_out_reg <= {mul_en_out_reg[1:0], mul_en_in};
    end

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

    // Partial sum calculation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_lo <= 16'd0;
            sum_hi <= 16'd0;
        end
        else begin
            sum_lo <= temp[0] + temp[1] + temp[2] + temp[3];
            sum_hi <= temp[4] + temp[5] + temp[6] + temp[7];
        end
    end

    // Final product calculation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_out_reg <= 16'd0;
        else
            mul_out_reg <= sum_lo + sum_hi;
    end

    // Output assignment
    assign mul_en_out = mul_en_out_reg[2];
    assign mul_out    = mul_en_out ? mul_out_reg : 16'd0;

endmodule
