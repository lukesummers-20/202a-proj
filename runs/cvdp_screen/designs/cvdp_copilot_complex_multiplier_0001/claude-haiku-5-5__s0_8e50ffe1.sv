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

    // Partial products (signed 16x16 -> 32-bit, exact)
    logic signed [31:0] ac;
    logic signed [31:0] bd;
    logic signed [31:0] ad;
    logic signed [31:0] bc;

    // Combinational next-result values
    logic signed [31:0] real_next;
    logic signed [31:0] imag_next;

    always_comb begin
        ac = a_real * b_real;
        bd = a_imag * b_imag;
        ad = a_real * b_imag;
        bc = a_imag * b_real;

        real_next = ac - bd;
        imag_next = ad + bc;
    end

    // One-cycle latency: results registered on clock edge,
    // asynchronous active-low reset clears outputs.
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
