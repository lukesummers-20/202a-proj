// ============================================================================
// File   : rtl/matrix_multiplier.sv
// Module : matrix_multiplier
// Desc   : Parameterized, purely combinational unsigned matrix multiplier.
//          C[ROW_A x COL_B] = A[ROW_A x COL_A] * B[ROW_B x COL_B], with ROW_B == COL_A.
//
// Flattening convention (LSB-first, row-major):
//   element (r,c) of a matrix with C columns occupies bits
//   [(r*C + c)*WIDTH +: WIDTH]
//   e.g. matrix_a = {a23,a22,a21,a13,a12,a11} for a 2x3 matrix.
// ============================================================================

module matrix_multiplier #(
    parameter int ROW_A               = 4,
    parameter int COL_A               = 4,
    parameter int ROW_B               = 4,
    parameter int COL_B               = 4,
    parameter int INPUT_DATA_WIDTH    = 8,
    // Worst case element: COL_A * (2^W-1)^2 < 2^(2W + ceil(log2(COL_A)))
    parameter int OUTPUT_DATA_WIDTH   = 2*INPUT_DATA_WIDTH + $clog2(COL_A)
)(
    input  logic [(ROW_A*COL_A*INPUT_DATA_WIDTH)-1:0]  matrix_a,
    input  logic [(ROW_B*COL_B*INPUT_DATA_WIDTH)-1:0]  matrix_b,
    output logic [(ROW_A*COL_B*OUTPUT_DATA_WIDTH)-1:0] matrix_c
);

    // Dimension compatibility check (elaboration-time)
    generate
        if (ROW_B != COL_A) begin : g_dim_check
            $error("matrix_multiplier: ROW_B (%0d) must equal COL_A (%0d)", ROW_B, COL_A);
        end
    endgenerate

    // Combinational multiply-accumulate
    always_comb begin : mac_blk
        logic [OUTPUT_DATA_WIDTH-1:0] acc;
        logic [INPUT_DATA_WIDTH-1:0]  a_elem;
        logic [INPUT_DATA_WIDTH-1:0]  b_elem;

        matrix_c = '0;

        for (int r = 0; r < ROW_A; r++) begin
            for (int c = 0; c < COL_B; c++) begin
                acc = '0;
                for (int k = 0; k < COL_A; k++) begin
                    a_elem = matrix_a[(r*COL_A + k)*INPUT_DATA_WIDTH +: INPUT_DATA_WIDTH];
                    b_elem = matrix_b[(k*COL_B + c)*INPUT_DATA_WIDTH +: INPUT_DATA_WIDTH];
                    acc    = acc + OUTPUT_DATA_WIDTH'(a_elem) * OUTPUT_DATA_WIDTH'(b_elem);
                end
                matrix_c[(r*COL_B + c)*OUTPUT_DATA_WIDTH +: OUTPUT_DATA_WIDTH] = acc;
            end
        end
    end

endmodule
