module multi_pipe_4bit #(
    parameter size = 4
) (
    input                       clk,      // Clock signal
    input                       rst_n,    // Active-low asynchronous reset
    input  [size-1:0]           mul_a,    // Multiplicand
    input  [size-1:0]           mul_b,    // Multiplier
    output reg [2*size-1:0]     mul_out   // Product
);

    // Zero-extended multiplicand (size zeros added at the MSB side)
    wire [2*size-1:0] a_ext = {{size{1'b0}}, mul_a};

    // Combinational partial products: shift multiplicand by i if mul_b[i] is 1, else 0
    wire [2*size-1:0] pp_comb [0:size-1];

    genvar i;
    generate
        for (i = 0; i < size; i = i + 1) begin : gen_pp
            assign pp_comb[i] = mul_b[i] ? (a_ext << i) : {(2*size){1'b0}};
        end
    endgenerate

    // Pipeline level 1: register the partial products
    reg [2*size-1:0] pp_reg [0:size-1];

    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (k = 0; k < size; k = k + 1)
                pp_reg[k] <= {(2*size){1'b0}};
        end else begin
            for (k = 0; k < size; k = k + 1)
                pp_reg[k] <= pp_comb[k];
        end
    end

    // Pipeline level 2: register intermediate pairwise sums
    // (size = 4 -> two intermediate sums)
    reg [2*size-1:0] sum_reg0;
    reg [2*size-1:0] sum_reg1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_reg0 <= {(2*size){1'b0}};
            sum_reg1 <= {(2*size){1'b0}};
        end else begin
            sum_reg0 <= pp_reg[0] + pp_reg[1];
            sum_reg1 <= pp_reg[2] + pp_reg[3];
        end
    end

    // Final product calculation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_out <= {(2*size){1'b0}};
        else
            mul_out <= sum_reg0 + sum_reg1;
    end

endmodule
