module complex_multiplier (
    input  logic               clk,
    input  logic               arst_n,
    input  logic signed [15:0] a_real,
    input  logic signed [15:0] a_imag,
    input  logic signed [15:0] b_real,
    input  logic signed [15:0] b_imag,
    output logic signed [31:0] result_real,
    output logic signed [31:0] result_imag
);

    // Full-precision partial products (16x16 signed -> 32-bit signed)
    logic signed [31:0] ac_prod;
    logic signed [31:0] bd_prod;
    logic signed [31:0] ad_prod;
    logic signed [31:0] bc_prod;

    // Combinational products and sums
    logic signed [31:0] real_next;
    logic signed [31:0] imag_next;

    assign ac_prod   = a_real * b_real;
    assign bd_prod   = a_imag * b_imag;
    assign ad_prod   = a_real * b_imag;
    assign bc_prod   = a_imag * b_real;

    assign real_next = ac_prod - bd_prod;
    assign imag_next = ad_prod + bc_prod;

    // One-cycle latency: results registered on clock edge
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            result_real <= '0;
            result_imag <= '0;
        end else begin
            result_real <= real_next;
            result_imag <= imag_next;
        end
    end

endmodule
