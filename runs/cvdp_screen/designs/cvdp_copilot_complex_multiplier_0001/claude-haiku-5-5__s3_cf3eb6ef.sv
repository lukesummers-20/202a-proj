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

    // Full-precision partial products (32-bit signed each)
    // Sums/differences of two such products need 33 bits to avoid overflow
    logic signed [32:0] ac_w, bd_w, ad_w, bc_w;
    logic signed [32:0] real_next, imag_next;

    always_comb begin
        ac_w = a_real * b_real;
        bd_w = b_imag * a_imag;
        ad_w = a_real * b_imag;
        bc_w = a_imag * b_real;

        real_next = ac_w - bd_w;   // (a*c) - (b*d)
        imag_next = ad_w + bc_w;   // (a*d) + (b*c)
    end

    // One-cycle latency: results registered on clock edge,
    // asynchronous active-low reset clears outputs.
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            result_real <= '0;
            result_imag <= '0;
        end else begin
            result_real <= real_next[31:0];
            result_imag <= imag_next[31:0];
        end
    end

endmodule
