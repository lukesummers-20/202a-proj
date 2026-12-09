module multi_pipe_4bit #(
    parameter size = 4
)(
    input                    clk,
    input                    rst_n,
    input      [size-1:0]    mul_a,
    input      [size-1:0]    mul_b,
    output reg [2*size-1:0]  mul_out
);

    // Step 1: Extend inputs with 'size' zero bits at the MSB side
    wire [2*size-1:0] ext_a = {{size{1'b0}}, mul_a};
    wire [2*size-1:0] ext_b = {{size{1'b0}}, mul_b};

    // Step 2: Partial products generation
    // If multiplier bit i is 1, multiplicand is shifted left by i; otherwise 0
    wire [2*size-1:0] pp [0:size-1];

    genvar i;
    generate
        for (i = 0; i < size; i = i + 1) begin : gen_pp
            assign pp[i] = mul_b[i] ? (ext_a << i) : {2*size{1'b0}};
        end
    endgenerate

    // Step 3: First pipeline level - pairwise partial sums registered
    reg [2*size-1:0] sum_lo;  // pp[0] + pp[1]
    reg [2*size-1:0] sum_hi;  // pp[2] + pp[3]

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_lo <= {2*size{1'b0}};
            sum_hi <= {2*size{1'b0}};
        end else begin
            sum_lo <= pp[0] + pp[1];
            sum_hi <= pp[2] + pp[3];
        end
    end

    // Step 4: Second pipeline level - final product register
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mul_out <= {2*size{1'b0}};
        end else begin
            mul_out <= sum_lo + sum_hi;
        end
    end

endmodule
