module multi_pipe_4bit #(
    parameter size = 4
)(
    input                       clk,
    input                       rst_n,
    input  [size-1:0]           mul_a,
    input  [size-1:0]           mul_b,
    output reg [2*size-1:0]     mul_out
);

    // Zero-extended multiplicand
    wire [2*size-1:0] a_ext = {{size{1'b0}}, mul_a};

    // Partial products: shift extended multiplicand by i when mul_b[i] is 1, else 0
    wire [2*size-1:0] pp [0:size-1];

    genvar i;
    generate
        for (i = 0; i < size; i = i + 1) begin : gen_pp
            assign pp[i] = mul_b[i] ? (a_ext << i) : {2*size{1'b0}};
        end
    endgenerate

    // First pipeline level: intermediate sums of partial products
    // (for size = 4, the partial products are grouped in two pairs)
    reg [2*size-1:0] sum_lo;
    reg [2*size-1:0] sum_hi;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_lo <= {2*size{1'b0}};
            sum_hi <= {2*size{1'b0}};
        end
        else begin
            sum_lo <= pp[0] + pp[1];
            sum_hi <= pp[2] + pp[3];
        end
    end

    // Second pipeline level: final product calculation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_out <= {2*size{1'b0}};
        else
            mul_out <= sum_lo + sum_hi;
    end

endmodule
