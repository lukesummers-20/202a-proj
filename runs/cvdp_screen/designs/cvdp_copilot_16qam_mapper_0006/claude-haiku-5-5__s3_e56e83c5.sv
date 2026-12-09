module qam16_demapper_interpolated #(
    parameter int N               = 4,   // Number of original (mapped) symbols, >= 2, multiple of 2
    parameter int OUT_WIDTH       = 4,   // Bits per output symbol (fixed at 4)
    parameter int IN_WIDTH        = 3,   // Bits per I/Q component (fixed at 3)
    parameter int ERROR_THRESHOLD = 1    // Max allowed |interpolated - expected| before flagging
) (
    input  logic [(N + N/2)*IN_WIDTH-1:0] I,
    input  logic [(N + N/2)*IN_WIDTH-1:0] Q,
    output logic [N*OUT_WIDTH-1:0]        bits,
    output logic                          error_flag
);

    // Slice a signed QAM16 level (-3,-1,1,3) to its 2-bit index.
    // Mapping: -3 -> 00, -1 -> 01, 1 -> 10, 3 -> 11.
    // Out-of-constellation values are resolved by nearest-level slicing.
    function automatic logic [1:0] slice_level(input logic signed [IN_WIDTH-1:0] x);
        logic [1:0] r;
        case (x)
            3'sd3:   r = 2'b11;
            3'sd1:   r = 2'b10;
            -3'sd1:  r = 2'b01;
            -3'sd3:  r = 2'b00;
            default: begin
                if (x >= 3'sd0)
                    r = {1'b1, (x >= 3'sd2)};
                else
                    r = {1'b0, (x > -3'sd2)};
            end
        endcase
        return r;
    endfunction

    always_comb begin
        int                       g;
        int                       p_map_a;
        int                       p_map_b;
        int                       p_int;
        int                       k;

        logic signed [IN_WIDTH-1:0] a_i, b_i, m_i;
        logic signed [IN_WIDTH-1:0] a_q, b_q, m_q;
        logic signed [IN_WIDTH:0]   sum_i, sum_q;
        logic signed [IN_WIDTH:0]   exp_i, exp_q;
        logic signed [IN_WIDTH:0]   dif_i, dif_q;
        logic        [IN_WIDTH:0]   abs_i, abs_q;

        // Defaults
        bits       = '0;
        error_flag = 1'b0;

        // Demap mapped symbols into bits
        // Mapped symbol k sits at sample index 3*(k/2) + 2*(k%2)
        for (k = 0; k < N; k++) begin
            p_map_a = 3 * (k / 2) + 2 * (k % 2);
            bits[k*OUT_WIDTH +: OUT_WIDTH] =
                {slice_level(I[p_map_a*IN_WIDTH +: IN_WIDTH]),
                 slice_level(Q[p_map_a*IN_WIDTH +: IN_WIDTH])};
        end

        // Error detection on interpolated samples
        // Group g: mapped at 3g, interpolated at 3g+1, mapped at 3g+2
        for (g = 0; g < N/2; g++) begin
            p_map_a = 3 * g;
            p_int   = 3 * g + 1;
            p_map_b = 3 * g + 2;

            a_i = I[p_map_a*IN_WIDTH +: IN_WIDTH];
            b_i = I[p_map_b*IN_WIDTH +: IN_WIDTH];
            m_i = I[p_int  *IN_WIDTH +: IN_WIDTH];

            a_q = Q[p_map_a*IN_WIDTH +: IN_WIDTH];
            b_q = Q[p_map_b*IN_WIDTH +: IN_WIDTH];
            m_q = Q[p_int  *IN_WIDTH +: IN_WIDTH];

            // Expected interpolated value = (a + b) / 2 (arithmetic shift)
            sum_i = a_i + b_i;
            sum_q = a_q + b_q;
            exp_i = sum_i >>> 1;
            exp_q = sum_q >>> 1;

            // Deviation of interpolated value from expected
            dif_i = m_i - exp_i;
            dif_q = m_q - exp_q;

            // Absolute deviation
            abs_i = dif_i[IN_WIDTH] ? -dif_i : dif_i;
            abs_q = dif_q[IN_WIDTH] ? -dif_q : dif_q;

            if ((abs_i > ERROR_THRESHOLD) || (abs_q > ERROR_THRESHOLD))
                error_flag = 1'b1;
        end
    end

endmodule
