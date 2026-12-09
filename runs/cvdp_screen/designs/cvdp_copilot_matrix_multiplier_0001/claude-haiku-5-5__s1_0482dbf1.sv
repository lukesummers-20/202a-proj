// ----------------------------------------------------------------------------
// matrix_multiplier.sv
// Parameterized, purely combinational unsigned matrix multiplier.
//
// Flattening convention (element (r,c) of a matrix with C columns lives at
// bit offset (r*C + c)*WIDTH, element 0 in the least significant bits):
//   matrix_a = {a23, a22, a21, a13, a12, a11}  for a 2x3 matrix A
//   matrix_b = {b32, b31, b22, b21, b12, b11}  for a 3x2 matrix B
//   matrix_c = {c22, c21, c12, c11}            for a 2x2 matrix C
// ----------------------------------------------------------------------------
module matrix_multiplier #(
    parameter int ROW_A             = 4,   // Rows of matrix_a
    parameter int COL_A             = 4,   // Columns of matrix_a
    parameter int ROW_B             = 4,   // Rows of matrix_b (must equal COL_A)
    parameter int COL_B             = 4,   // Columns of matrix_b
    parameter int INPUT_DATA_WIDTH  = 8,   // Bit-width of each input element
    // Worst case: COL_A products of (2^W-1)^2, so width = 2W + ceil(log2(COL_A))
    parameter int OUTPUT_DATA_WIDTH = 2*INPUT_DATA_WIDTH + $clog2(COL_A)
)(
    input  logic [(ROW_A*COL_A*INPUT_DATA_WIDTH)-1:0]  matrix_a,
    input  logic [(ROW_B*COL_B*INPUT_DATA_WIDTH)-1:0]  matrix_b,
    output logic [(ROW_A*COL_B*OUTPUT_DATA_WIDTH)-1:0] matrix_c
);

    // Elaboration-time dimension compatibility check
    generate
        if (COL_A != ROW_B) begin : g_dim_check
            $error("matrix_multiplier: COL_A (%0d) must equal ROW_B (%0d)", COL_A, ROW_B);
        end
    endgenerate

    // Internal working signals
    logic [OUTPUT_DATA_WIDTH-1:0] acc;
    logic [INPUT_DATA_WIDTH-1:0]  a_el;
    logic [INPUT_DATA_WIDTH-1:0]  b_el;
    int i, j, k;

    always_comb begin
        matrix_c = '0;
        for (i = 0; i < ROW_A; i++) begin
            for (j = 0; j < COL_B; j++) begin
                acc = '0;
                for (k = 0; k < COL_A; k++) begin
                    a_el = matrix_a[((i*COL_A)+k)*INPUT_DATA_WIDTH +: INPUT_DATA_WIDTH];
                    b_el = matrix_b[((k*COL_B)+j)*INPUT_DATA_WIDTH +: INPUT_DATA_WIDTH];
                    // Extend operands before multiplying to avoid truncation
                    acc  = acc + (OUTPUT_DATA_WIDTH'(a_el) * OUTPUT_DATA_WIDTH'(b_el));
                end
                matrix_c[((i*COL_B)+j)*OUTPUT_DATA_WIDTH +: OUTPUT_DATA_WIDTH] = acc;
            end
        end
    end

endmodule
