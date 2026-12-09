module complex_multiplier (
    input  logic               clk,
    input  logic               arst_n,       // asynchronous active-low reset
    input  logic signed [15:0] a_real,
    input  logic signed [15:0] a_imag,
    input  logic signed [15:0] b_real,
    input  logic signed [15:0] b_imag,
    output logic signed [31:0] result_real,
    output logic signed [31:0] result_imag
);

    // Full-precision 32-bit signed partial products
    logic signed [31:0] ac_prod;
    logic signed [31:0] bd_prod;
    logic signed [31:0] ad_prod;
    logic signed [31:0] bc_prod;

    // 33-bit sums to avoid intermediate overflow before truncation to 32 bits
    logic signed [32:0] real_sum;
    logic signed [32:0] imag_sum;

    assign ac_prod = a_real * b_real;
    assign bd_prod = a_imag * b_imag;
    assign ad_prod = a_real * b_imag;
    assign bc_prod = a_imag * b_real;

    assign real_sum = $signed({ac_prod[31], ac_prod}) - $signed({bd_prod[31], bd_prod});
    assign imag_sum = $signed({ad_prod[31], ad_prod}) + $signed({bc_prod[31], bc_prod});

    // Registered output: one-cycle latency
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            result_real <= '0;
            result_imag <= '0;
        end
        else begin
            result_real <= real_sum[31:0];
            result_imag <= imag_sum[31:0];
        end
    end

endmodule
