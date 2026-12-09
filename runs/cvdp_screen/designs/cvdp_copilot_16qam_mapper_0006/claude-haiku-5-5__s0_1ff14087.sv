module qam16_demapper_interpolated #(
    parameter int N               = 4,   // Number of original (mapped) symbols, >= 2, multiple of 2
    parameter int OUT_WIDTH       = 4,   // Fixed at 4
    parameter int IN_WIDTH        = 3,   // Fixed at 3
    parameter int ERROR_THRESHOLD = 1    // Max allowed |interpolated - expected| per component
)(
    input  logic [(N + N/2)*IN_WIDTH-1:0] I,
    input  logic [(N + N/2)*IN_WIDTH-1:0] Q,
    output logic [N*OUT_WIDTH-1:0]        bits,
    output logic                          error_flag
);

    localparam int NG    = N / 2;          // Number of groups (mapped, interp, mapped)
    localparam int CALC_W = IN_WIDTH + 1;  // Width for sum / difference calculations

    // Map a QAM16 level (-3, -1, 1, 3) in 3-bit two's complement to 2 bits
    //  -3 -> 00, -1 -> 01, 1 -> 10, 3 -> 11
    function automatic logic [1:0] level_to_bits(input logic [IN_WIDTH-1:0] v);
        case (v)
            3'b101:  level_to_bits = 2'b00; // -3
            3'b111:  level_to_bits = 2'b01; // -1
            3'b001:  level_to_bits = 2'b10; //  1
            3'b011:  level_to_bits = 2'b11; //  3
            default: level_to_bits = 2'b00;
        endcase
    endfunction

    always_comb begin : demap_and_check
        error_flag = 1'b0;
        bits       = '0;

        for (int g = 0; g < NG; g++) begin : grp
            // Raw samples for this group: mapped, interpolated, mapped
            logic signed [IN_WIDTH-1:0] i_m1, i_ip, i_m2;
            logic signed [IN_WIDTH-1:0] q_m1, q_ip, q_m2;

            // Sum / expected / difference / absolute difference (IN_WIDTH+1 bits)
            logic signed [CALC_W-1:0] i_sum, i_exp, i_diff, i_abs;
            logic signed [CALC_W-1:0] q_sum, q_exp, q_diff, q_abs;

            i_m1 = I[(3*g)   * IN_WIDTH +: IN_WIDTH];
            i_ip = I[(3*g+1) * IN_WIDTH +: IN_WIDTH];
            i_m2 = I[(3*g+2) * IN_WIDTH +: IN_WIDTH];

            q_m1 = Q[(3*g)   * IN_WIDTH +: IN_WIDTH];
            q_ip = Q[(3*g+1) * IN_WIDTH +: IN_WIDTH];
            q_m2 = Q[(3*g+2) * IN_WIDTH +: IN_WIDTH];

            // Expected interpolated value = (m1 + m2) / 2 (arithmetic shift)
            i_sum  = $signed(i_m1) + $signed(i_m2);
            i_exp  = i_sum >>> 1;
            i_diff = $signed(i_ip) - i_exp;
            i_abs  = i_diff[CALC_W-1] ? -i_diff : i_diff;

            q_sum  = $signed(q_m1) + $signed(q_m2);
            q_exp  = q_sum >>> 1;
            q_diff = $signed(q_ip) - q_exp;
            q_abs  = q_diff[CALC_W-1] ? -q_diff : q_diff;

            // Error detection on interpolated samples
            if ((i_abs > ERROR_THRESHOLD) || (q_abs > ERROR_THRESHOLD))
                error_flag = 1'b1;

            // Demap the two mapped symbols of this group
            // Symbol 2g   <- mapped sample at 3g
            // Symbol 2g+1 <- mapped sample at 3g+2
            bits[(2*g)   * OUT_WIDTH +: OUT_WIDTH] = {level_to_bits(i_m1), level_to_bits(q_m1)};
            bits[(2*g+1) * OUT_WIDTH +: OUT_WIDTH] = {level_to_bits(i_m2), level_to_bits(q_m2)};
        end
    end

endmodule
