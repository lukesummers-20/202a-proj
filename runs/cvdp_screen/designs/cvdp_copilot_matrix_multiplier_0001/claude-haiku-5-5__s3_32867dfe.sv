// ============================================================================
// Module: matrix_multiplier
// Description: Parameterized, purely combinational unsigned matrix multiplier.
//   matrix_c = matrix_a (ROW_A x COL_A) * matrix_b (ROW_B x COL_B)
//   Requires COL_A == ROW_B.
//
// Flattening convention (LSB-first, row-major):
//   element (r,c) of a matrix with C columns and element width W occupies
//   bits [((r*C + c)*W) +: W].
// ============================================================================
module matrix_multiplier #(
    parameter int ROW_A               = 4,
    parameter int COL_A               = 4,
    parameter int ROW_B               = 4,
    parameter int COL_B               = 4,
    parameter int INPUT_DATA_WIDTH    = 8,
    // Enough bits to hold the sum of COL_A products of two INPUT_DATA_WIDTH-bit values
    parameter int OUTPUT_DATA_WIDTH   = 2*INPUT_DATA_WIDTH + $clog2(COL_A)
)(
    input  logic [(ROW_A*COL_A*INPUT_DATA_WIDTH)-1:0]    matrix_a,
    input  logic [(ROW_B*COL_B*INPUT_DATA_WIDTH)-1:0]    matrix_b,
    output logic [(ROW_A*COL_B*OUTPUT_DATA_WIDTH)-1:0]   matrix_c
);

    // Dimension compatibility check (elaboration-time)
    generate
        if (COL_A != ROW_B) begin : g_dim_check
            $error("matrix_multiplier: COL_A (%0d) must equal ROW_B (%0d)", COL_A, ROW_B);
        end
    endgenerate

    // Combinational multiply-accumulate
    always_comb begin : mac_block
        logic [OUTPUT_DATA_WIDTH-1:0]     acc;
        logic [OUTPUT_DATA_WIDTH-1:0]     a_ext;
        logic [OUTPUT_DATA_WIDTH-1:0]     b_ext;
        logic [OUTPUT_DATA_WIDTH-1:0]     prod;
        logic [INPUT_DATA_WIDTH-1:0]      a_elem;
        logic [INPUT_DATA_WIDTH-1:0]      b_elem;
        int                               i;
        int                               j;
        int                               k;

        matrix_c = '0;

        for (i = 0; i < ROW_A; i++) begin
            for (j = 0; j < COL_B; j++) begin
                acc = '0;
                for (k = 0; k < COL_A; k++) begin
                    a_elem = matrix_a[((i*COL_A + k)*INPUT_DATA_WIDTH) +: INPUT_DATA_WIDTH];
                    b_elem = matrix_b[((k*COL_B + j)*INPUT_DATA_WIDTH) +: INPUT_DATA_WIDTH];
                    a_ext  = {{(OUTPUT_DATA_WIDTH-INPUT_DATA_WIDTH){1'b0}}, a_elem};
                    b_ext  = {{(OUTPUT_DATA_WIDTH-INPUT_DATA_WIDTH){1'b0}}, b_elem};
                    prod   = a_ext * b_ext;
                    acc    = acc + prod;
                end
                matrix_c[((i*COL_B + j)*OUTPUT_DATA_WIDTH) +: OUTPUT_DATA_WIDTH] = acc;
            end
        end
    end

endmodule
