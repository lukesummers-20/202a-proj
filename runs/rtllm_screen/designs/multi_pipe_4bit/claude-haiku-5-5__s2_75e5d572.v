module multi_pipe_4bit #(
    parameter size = 4
)(
    input  wire                 clk,
    input  wire                 rst_n,
    input  wire [size-1:0]      mul_a,
    input  wire [size-1:0]      mul_b,
    output reg  [2*size-1:0]    mul_out
);

    // Extended multiplicand (size zero bits prepended)
    wire [2*size-1:0] a_ext = {{size{1'b0}}, mul_a};

    // Partial products: shift extended multiplicand by i when mul_b[i] is 1
    wire [2*size-1:0] pp [0:size-1];

    genvar i;
    generate
        for (i = 0; i < size; i = i + 1) begin : gen_pp
            assign pp[i] = mul_b[i] ? (a_ext << i) : {(2*size){1'b0}};
        end
    endgenerate

    // Pipeline level 1: intermediate sums of partial products
    reg [2*size-1:0] sum_lo;
    reg [2*size-1:0] sum_hi;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_lo <= {(2*size){1'b0}};
            sum_hi <= {(2*size){1'b0}};
        end else begin
            sum_lo <= pp[0] + pp[1];
            sum_hi <= pp[2] + pp[3];
        end
    end

    // Pipeline level 2: final product
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mul_out <= {(2*size){1'b0}};
        end else begin
            mul_out <= sum_lo + sum_hi;
        end
    end

endmodule
