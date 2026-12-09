// ============================================================================
// Module      : matrix_multiplier
// Description : Parameterized, fully combinational unsigned matrix multiplier.
//               C[ROW_A x COL_B] = A[ROW_A x COL_A] * B[ROW_B x COL_B],
//               where ROW_B must equal COL_A.
//
// Flattening  : Element (r,c) of a matrix with C columns is stored at
//               bit offset ((r*C + c) * WIDTH), i.e. row-major, LSB first.
//               Example: matrix_a = {a23,a22,a21,a13,a12,a11}
// ============================================================================
module matrix_multiplier #(
    parameter int ROW_A               = 4,
    parameter int COL_A               = 4,
    parameter int ROW_B               = 4,
    parameter int COL_B               = 4,
    parameter int INPUT_DATA_WIDTH    = 8,
    // Each output element is a sum of COL_A products of two INPUT_DATA_WIDTH
    // unsigned values. Max sum = COL_A*(2^W-1)^2 < 2^(2W + ceil(log2(COL_A))).
    parameter int OUTPUT_DATA_WIDTH   = 2*INPUT_DATA_WIDTH + $clog2(COL_A)
)(
    input  logic [(ROW_A*COL_A*INPUT_DATA_WIDTH)-1:0]  matrix_a,
    input  logic [(ROW_B*COL_B*INPUT_DATA_WIDTH)-1:0]  matrix_b,
    output logic [(ROW_A*COL_B*OUTPUT_DATA_WIDTH)-1:0] matrix_c
);

    // ------------------------------------------------------------------------
    // Compile-time dimension compatibility check
    // ------------------------------------------------------------------------
    generate
        if (ROW_B != COL_A) begin : g_dim_check
            $error("matrix_multiplier: ROW_B (%0d) must equal COL_A (%0d) for matrix multiplication.",
                   ROW_B, COL_A);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Combinational multiply-accumulate
    // ------------------------------------------------------------------------
    always_comb begin : mac_block
        logic [INPUT_DATA_WIDTH-1:0]  a_elem;
        logic [INPUT_DATA_WIDTH-1:0]  b_elem;
        logic [OUTPUT_DATA_WIDTH-1:0] prod;
        logic [OUTPUT_DATA_WIDTH-1:0] acc;

        for (int i = 0; i < ROW_A; i++) begin
            for (int j = 0; j < COL_B; j++) begin
                acc = '0;
                for (int k = 0; k < COL_A; k++) begin
                    a_elem = matrix_a[((i*COL_A) + k)*INPUT_DATA_WIDTH +: INPUT_DATA_WIDTH];
                    b_elem = matrix_b[((k*COL_B) + j)*INPUT_DATA_WIDTH +: INPUT_DATA_WIDTH];
                    prod   = a_elem * b_elem;   // operands extended to OUTPUT width: no overflow
                    acc    = acc + prod;
                end
                matrix_c[((i*COL_B) + j)*OUTPUT_DATA_WIDTH +: OUTPUT_DATA_WIDTH] = acc;
            end
        end
    end

endmodule
