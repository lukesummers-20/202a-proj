module qam16_demapper_interpolated #(
    parameter int N               = 4,   // Number of original (mapped) input symbols, multiple of 2
    parameter int OUT_WIDTH       = 4,   // Bit width of each output symbol (fixed at 4)
    parameter int IN_WIDTH        = 3,   // Bit width of I/Q components (fixed at 3)
    parameter int ERROR_THRESHOLD = 1    // Max allowed |interpolated - expected| before error
) (
    input  logic [(N + N/2)*IN_WIDTH-1:0] I,
    input  logic [(N + N/2)*IN_WIDTH-1:0] Q,
    output logic [N*OUT_WIDTH-1:0]        bits,
    output logic                          error_flag
);

    // Map a signed IN_WIDTH-bit QAM16 level to its 2-bit Gray-free code:
    // -3 -> 00, -1 -> 01, 1 -> 10, 3 -> 11 (nearest-level slicing for off-grid values)
    function automatic logic [1:0] slice_level(input logic [IN_WIDTH-1:0] v);
        logic signed [IN_WIDTH-1:0] s;
        s = v;
        if (s >= 2)          slice_level = 2'b11;
        else if (s >= 0)     slice_level = 2'b10;
        else if (s >= -2)    slice_level = 2'b01;
        else                 slice_level = 2'b00;
    endfunction

    always_comb begin : demap_blk
        logic signed [IN_WIDTH:0] ea_i, em_i, eb_i;
        logic signed [IN_WIDTH:0] ea_q, em_q, eb_q;
        logic signed [IN_WIDTH:0] sum_i, avg_i, dif_i;
        logic signed [IN_WIDTH:0] sum_q, avg_q, dif_q;
        logic        [IN_WIDTH:0] ad_i, ad_q;

        error_flag = 1'b0;
        bits       = '0;

        for (int g = 0; g < N/2; g++) begin
            // Sign-extended parsing of the group: mapped A, interpolated, mapped B
            ea_i = $signed(I[(3*g)*IN_WIDTH   +: IN_WIDTH]);
            em_i = $signed(I[(3*g+1)*IN_WIDTH +: IN_WIDTH]);
            eb_i = $signed(I[(3*g+2)*IN_WIDTH +: IN_WIDTH]);

            ea_q = $signed(Q[(3*g)*IN_WIDTH   +: IN_WIDTH]);
            em_q = $signed(Q[(3*g+1)*IN_WIDTH +: IN_WIDTH]);
            eb_q = $signed(Q[(3*g+2)*IN_WIDTH +: IN_WIDTH]);

            // Expected interpolated value = (A + B) / 2
            sum_i = ea_i + eb_i;
            avg_i = sum_i >>> 1;
            sum_q = ea_q + eb_q;
            avg_q = sum_q >>> 1;

            // Deviation of interpolated sample from expected value
            dif_i = em_i - avg_i;
            dif_q = em_q - avg_q;

            ad_i = (dif_i < 0) ? -dif_i : dif_i;
            ad_q = (dif_q < 0) ? -dif_q : dif_q;

            if ((ad_i > ERROR_THRESHOLD) || (ad_q > ERROR_THRESHOLD))
                error_flag = 1'b1;

            // Demap mapped symbols: MSBs from I, LSBs from Q
            bits[(2*g)*OUT_WIDTH   +: OUT_WIDTH] = {slice_level(I[(3*g)*IN_WIDTH   +: IN_WIDTH]),
                                                    slice_level(Q[(3*g)*IN_WIDTH   +: IN_WIDTH])};
            bits[(2*g+1)*OUT_WIDTH +: OUT_WIDTH] = {slice_level(I[(3*g+2)*IN_WIDTH +: IN_WIDTH]),
                                                    slice_level(Q[(3*g+2)*IN_WIDTH +: IN_WIDTH])};
        end
    end

endmodule
