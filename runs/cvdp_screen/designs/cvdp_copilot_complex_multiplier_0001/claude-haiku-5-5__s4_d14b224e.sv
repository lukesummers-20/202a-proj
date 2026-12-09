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

    // Partial products (signed 16x16 -> 32-bit)
    logic signed [31:0] ac;
    logic signed [31:0] bd;
    logic signed [31:0] ad;
    logic signed [31:0] bc;

    // Next-state values
    logic signed [31:0] real_next;
    logic signed [31:0] imag_next;

    assign ac = a_real * b_real;
    assign bd = b_imag * a_imag;
    assign ad = a_real * b_imag;
    assign bc = a_imag * b_real;

    // (ac - bd) + j(ad + bc)
    assign real_next = ac - bd;
    assign imag_next = ad + bc;

    // Registered output: one-cycle latency, asynchronous active-low reset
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
